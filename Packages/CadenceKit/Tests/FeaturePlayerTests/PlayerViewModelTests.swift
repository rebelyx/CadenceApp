import CoreDomain
import Foundation
import XCTest
@testable import FeaturePlayer

@MainActor
private final class CountingEngine: AudioEnginePlaying {
    private(set) var loadedURLs: [URL] = []
    private(set) var playCount = 0
    private(set) var lastVolume: Float = 1
    let statesStream: AsyncStream<PlaybackState>

    init() {
        statesStream = AsyncStream { _ in }
    }

    func load(url: URL) async throws { loadedURLs.append(url) }
    func play() { playCount += 1 }
    func pause() {}
    func seek(to time: TimeInterval) {}
    func setVolume(_ volume: Float) { lastVolume = volume }
}

@MainActor
final class PlayerViewModelTests: XCTestCase {
    private func song(_ id: String) -> Song {
        Song(id: id, title: id, artist: "artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://\(id)")!)
    }

    /// `PlayerView` drives this from `.task(id:)`, which SwiftUI re-runs whenever the Player tab
    /// reappears. Re-running it for the song that's already playing must not reload it (that
    /// restarted the song from 0:00 on every tab switch).
    func testCrossfadeToTheSongAlreadyStartedDoesNotReloadIt() async {
        let engine = CountingEngine()
        let viewModel = PlayerViewModel(engine: engine)

        await viewModel.crossfadeToCurrentQueueSong(song("a"), fadeDuration: 0)
        await viewModel.crossfadeToCurrentQueueSong(song("a"), fadeDuration: 0)

        XCTAssertEqual(engine.loadedURLs.count, 1)
        XCTAssertEqual(engine.playCount, 1)
        XCTAssertEqual(engine.lastVolume, 1)
    }

    func testCrossfadeToADifferentSongLoadsIt() async {
        let engine = CountingEngine()
        let viewModel = PlayerViewModel(engine: engine)

        await viewModel.crossfadeToCurrentQueueSong(song("a"), fadeDuration: 0)
        await viewModel.crossfadeToCurrentQueueSong(song("b"), fadeDuration: 0)

        XCTAssertEqual(engine.loadedURLs.map(\.host), ["a", "b"])
    }
}
