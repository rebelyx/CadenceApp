import Combine
import CoreDomain
import Foundation
import XCTest
@testable import FeatureReels

private func makeSong(_ id: String) -> Song {
    Song(id: id, title: "Title \(id)", artist: "Artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://\(id)")!)
}

private struct StubCatalogFetcher: CombineSongCatalogFetching {
    let songs: [Song]

    func catalogPublisher() -> AnyPublisher<[CatalogItem], Error> {
        let items = songs.map { CatalogItem(song: $0, stats: SongStats(likeCount: 100), viewer: SongViewerState(isLiked: false)) }
        return Just(items).setFailureType(to: Error.self).eraseToAnyPublisher()
    }
}

private struct NoopLikeWriter: LikeWriting {
    func setLiked(_ isLiked: Bool, songID: String) async throws {}
}

private struct NoopImageFetcher: CombineImageFetching {
    func imagePublisher(for url: URL) -> AnyPublisher<Data, Error> {
        Just(Data()).setFailureType(to: Error.self).eraseToAnyPublisher()
    }
}

private final class StubAudioFetcher: CombineAudioFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var _requestedSongIDs: [String] = []
    var requestedSongIDs: [String] { lock.withLock { _requestedSongIDs } }

    func audioDataPublisher(songID: String) -> AnyPublisher<Data, Error> {
        lock.withLock { _requestedSongIDs.append(songID) }
        return Just(Data([1, 2, 3])).setFailureType(to: Error.self).eraseToAnyPublisher()
    }
}

private final class StubEngine: AudioEnginePlaying, PlaybackRateControlling, @unchecked Sendable {
    private let continuation: AsyncStream<PlaybackState>.Continuation
    let statesStream: AsyncStream<PlaybackState>
    private(set) var loadedURLs: [URL] = []
    private(set) var playCallCount = 0
    private(set) var lastRate: Float = 1.0
    private(set) var rateCallCount = 0

    init() {
        var continuation: AsyncStream<PlaybackState>.Continuation!
        statesStream = AsyncStream { continuation = $0 }
        self.continuation = continuation
    }

    func load(url: URL) async throws {
        loadedURLs.append(url)
    }

    func play() {
        playCallCount += 1
        continuation.yield(PlaybackState(isPlaying: true, currentTime: 0, duration: 10))
    }

    func pause() {
        continuation.yield(PlaybackState(isPlaying: false, currentTime: 0, duration: 10))
    }

    func seek(to time: TimeInterval) {}
    func setVolume(_ volume: Float) {}
    func setPlaybackRate(_ rate: Float) {
        lastRate = rate
        rateCallCount += 1
    }
}

@MainActor
final class ReelsViewModelTests: XCTestCase {
    /// The whole point of "songs 2_1-2_9 only" — the shared 17-song catalog must be narrowed
    /// down to just this feed's set, right in the Combine response-handling chain.
    func testCatalogIsFilteredToOnlyTheReelSongIDs() async throws {
        let allSongs = (1...17).map { makeSong("song\($0)") }
        let reelIDs = Set((9...17).map { "song\($0)" })
        let viewModel = ReelsViewModel(
            catalog: StubCatalogFetcher(songs: allSongs),
            imageFetcher: NoopImageFetcher(),
            audioFetcher: StubAudioFetcher(),
            engine: StubEngine(),
            reelSongIDs: reelIDs,
            likes: LikesStore(writer: NoopLikeWriter())
        )

        try await waitUntil { viewModel.songs.count == 9 }

        XCTAssertEqual(Set(viewModel.songs.map(\.id)), reelIDs)
    }

    func testSongBecomingVisibleFetchesAudioAndPlaysIt() async throws {
        let song = makeSong("song9")
        let audioFetcher = StubAudioFetcher()
        let engine = StubEngine()
        let viewModel = ReelsViewModel(
            catalog: StubCatalogFetcher(songs: [song]),
            imageFetcher: NoopImageFetcher(),
            audioFetcher: audioFetcher,
            engine: engine,
            reelSongIDs: ["song9"],
            likes: LikesStore(writer: NoopLikeWriter())
        )

        viewModel.songBecameVisible(song)

        try await waitUntil { engine.playCallCount > 0 }

        XCTAssertEqual(audioFetcher.requestedSongIDs, ["song9"])
        XCTAssertEqual(engine.loadedURLs.count, 1)
        XCTAssertTrue(viewModel.isPlaying)
    }

    /// A second visibility call for the *same* song shouldn't re-fetch/re-play it from scratch.
    func testSameSongBecomingVisibleAgainDoesNotRefetch() async throws {
        let song = makeSong("song9")
        let audioFetcher = StubAudioFetcher()
        let engine = StubEngine()
        let viewModel = ReelsViewModel(
            catalog: StubCatalogFetcher(songs: [song]),
            imageFetcher: NoopImageFetcher(),
            audioFetcher: audioFetcher,
            engine: engine,
            reelSongIDs: ["song9"],
            likes: LikesStore(writer: NoopLikeWriter())
        )

        viewModel.songBecameVisible(song)
        try await waitUntil { engine.playCallCount > 0 }
        viewModel.songBecameVisible(song)

        XCTAssertEqual(audioFetcher.requestedSongIDs, ["song9"])
    }

    func testTogglePlayPauseCallsThroughToTheEngine() async throws {
        let song = makeSong("song9")
        let engine = StubEngine()
        let viewModel = ReelsViewModel(
            catalog: StubCatalogFetcher(songs: [song]),
            imageFetcher: NoopImageFetcher(),
            audioFetcher: StubAudioFetcher(),
            engine: engine,
            reelSongIDs: ["song9"],
            likes: LikesStore(writer: NoopLikeWriter())
        )
        viewModel.songBecameVisible(song)
        // Wait for the ViewModel's own `isPlaying` to catch up, not just the engine's call
        // count — `observeEngineState`'s `for await` loop propagates state asynchronously, so
        // checking the engine directly races ahead of what `togglePlayPause()` itself reads.
        try await waitUntil { viewModel.isPlaying }

        viewModel.togglePlayPause()
        try await waitUntil { !viewModel.isPlaying }

        viewModel.togglePlayPause()
        try await waitUntil { viewModel.isPlaying }
        XCTAssertEqual(engine.playCallCount, 2)
    }

    /// Long-press-to-fast-forward: holding sets 2x, letting go snaps back to 1x, and the page
    /// overlay's `isFastForwarding` follows. A repeated `.changed` report must not re-issue the
    /// rate change.
    func testSetFastForwardChangesEnginePlaybackRate() {
        let engine = StubEngine()
        let viewModel = ReelsViewModel(
            catalog: StubCatalogFetcher(songs: []),
            imageFetcher: NoopImageFetcher(),
            audioFetcher: StubAudioFetcher(),
            engine: engine,
            reelSongIDs: [],
            likes: LikesStore(writer: NoopLikeWriter())
        )

        viewModel.setFastForward(true)
        XCTAssertEqual(engine.lastRate, 2.0)
        XCTAssertTrue(viewModel.isFastForwarding)

        viewModel.setFastForward(true)
        XCTAssertEqual(engine.rateCallCount, 1, "a repeated report while held must not call setPlaybackRate again")

        viewModel.setFastForward(false)
        XCTAssertEqual(engine.lastRate, 1.0)
        XCTAssertFalse(viewModel.isFastForwarding)
    }

    private func makeViewModel(
        song: Song,
        audioFetcher: any CombineAudioFetching = StubAudioFetcher(),
        engine: StubEngine
    ) -> ReelsViewModel {
        ReelsViewModel(
            catalog: StubCatalogFetcher(songs: [song]),
            imageFetcher: NoopImageFetcher(),
            audioFetcher: audioFetcher,
            engine: engine,
            reelSongIDs: [song.id],
            likes: LikesStore(writer: NoopLikeWriter())
        )
    }

    /// Short-video convention: leaving the tab and coming back continues the same song,
    /// without reloading it and without the user having to press play.
    func testReturningToTheScreenResumesWithoutReloading() async throws {
        let song = makeSong("song9")
        let engine = StubEngine()
        let viewModel = makeViewModel(song: song, engine: engine)
        try await waitUntil { viewModel.songs.count == 1 }
        viewModel.songBecameVisible(song)
        try await waitUntil { viewModel.isPlaying }

        viewModel.screenWillDisappear()
        try await waitUntil { !viewModel.isPlaying }
        viewModel.screenWillAppear()

        try await waitUntil { viewModel.isPlaying }
        XCTAssertEqual(engine.loadedURLs.count, 1)
        XCTAssertEqual(engine.playCallCount, 2)
    }

    /// A pause the user chose survives a tab round-trip.
    func testReturningAfterAManualPauseStaysPaused() async throws {
        let song = makeSong("song9")
        let engine = StubEngine()
        let viewModel = makeViewModel(song: song, engine: engine)
        try await waitUntil { viewModel.songs.count == 1 }
        viewModel.songBecameVisible(song)
        try await waitUntil { viewModel.isPlaying }
        viewModel.togglePlayPause()
        try await waitUntil { !viewModel.isPlaying }

        viewModel.screenWillDisappear()
        viewModel.screenWillAppear()

        XCTAssertEqual(engine.playCallCount, 1)
    }

    /// Leaving while the song is still loading cancels that load. Coming back must load it
    /// again — before the fix, the de-dup guard in `songBecameVisible` kept that page silent forever.
    func testReturningAfterLeavingMidLoadReloadsTheSong() async throws {
        let song = makeSong("song9")
        let audioFetcher = DelayedAudioFetcher()
        let engine = StubEngine()
        let viewModel = makeViewModel(song: song, audioFetcher: audioFetcher, engine: engine)
        try await waitUntil { viewModel.songs.count == 1 }

        viewModel.songBecameVisible(song)
        viewModel.screenWillDisappear()
        viewModel.screenWillAppear()

        try await waitUntil { engine.playCallCount > 0 }
        XCTAssertEqual(audioFetcher.requestedSongIDs, ["song9", "song9"])
        XCTAssertEqual(engine.loadedURLs.count, 1)
    }
}

/// Delivers the audio after a short delay, so a test can leave the screen while it's in flight.
private final class DelayedAudioFetcher: CombineAudioFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var _requestedSongIDs: [String] = []
    var requestedSongIDs: [String] { lock.withLock { _requestedSongIDs } }

    func audioDataPublisher(songID: String) -> AnyPublisher<Data, Error> {
        lock.withLock { _requestedSongIDs.append(songID) }
        return Just(Data([1, 2, 3]))
            .delay(for: .milliseconds(150), scheduler: DispatchQueue.global())
            .setFailureType(to: Error.self)
            .eraseToAnyPublisher()
    }
}

@MainActor
private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline {
            XCTFail("condition not met within \(timeout)s")
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}
