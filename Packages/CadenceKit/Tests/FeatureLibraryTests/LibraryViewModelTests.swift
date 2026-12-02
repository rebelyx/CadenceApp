import CoreDomain
import Foundation
import XCTest
@testable import FeatureLibrary

private func catalogItems(_ songs: [Song], likeCount: Int = 100) -> [CatalogItem] {
    songs.map { CatalogItem(song: $0, stats: SongStats(likeCount: likeCount), viewer: SongViewerState(isLiked: false)) }
}

private struct NoopLikeWriter: LikeWriting {
    func setLiked(_ isLiked: Bool, songID: String) async throws {}
}

private struct StubCatalogFetcher: SongCatalogFetching {
    let result: Result<[Song], Error>

    func fetchCatalog() async throws -> [CatalogItem] {
        catalogItems(try result.get())
    }
}

/// Lets a test observe view-model state *while* the network fetch is still in flight, by
/// holding `fetchCatalog()` suspended until the test explicitly calls `release()`.
private final class GatedCatalogFetcher: SongCatalogFetching, @unchecked Sendable {
    private let result: Result<[Song], Error>
    private var continuation: CheckedContinuation<Void, Never>?
    private let lock = NSLock()

    init(result: Result<[Song], Error>) {
        self.result = result
    }

    func release() {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume()
    }

    func fetchCatalog() async throws -> [CatalogItem] {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            self.continuation = continuation
            lock.unlock()
        }
        return catalogItems(try result.get())
    }
}

private final class StubCatalogCache: SongCatalogCaching, @unchecked Sendable {
    private let lock = NSLock()
    private var cached: [Song]?
    private(set) var stored: [Song]?

    init(cached: [Song]? = nil) {
        self.cached = cached
    }

    func loadCachedCatalog() -> [Song]? {
        lock.withLock { cached }
    }

    func store(_ songs: [Song]) {
        lock.withLock { stored = songs }
    }
}

private struct NoopImageFetcher: ImageFetching {
    func fetchImageData(from url: URL) async throws -> Data {
        Data()
    }
}

private let sampleSong = Song(id: "song1", title: "Test", artist: "Artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://song1")!)
private let staleSong = Song(id: "song0", title: "Stale Cached Song", artist: "Artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://song0")!)

@MainActor
final class LibraryViewModelTests: XCTestCase {
    func testStartsInLoadingStateWithNoCache() {
        let viewModel = LibraryViewModel(
            catalog: StubCatalogFetcher(result: .success([])),
            imageFetcher: NoopImageFetcher(),
            catalogCache: StubCatalogCache(),
            likes: LikesStore(writer: NoopLikeWriter())
        )

        XCTAssertEqual(viewModel.loadState, .loading)
        XCTAssertEqual(viewModel.songs, [])
    }

    func testLoadSuccessPopulatesSongsAndMarksLoaded() async {
        let cache = StubCatalogCache()
        let viewModel = LibraryViewModel(
            catalog: StubCatalogFetcher(result: .success([sampleSong])),
            imageFetcher: NoopImageFetcher(),
            catalogCache: cache,
            likes: LikesStore(writer: NoopLikeWriter())
        )

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.songs, [sampleSong])
        // The freshly fetched catalog is what gets persisted for next launch's cold start.
        XCTAssertEqual(cache.stored, [sampleSong])
    }

    /// The fetched stats land in the shared store, which is where the row's number comes from.
    func testLoadPublishesLikeCountsThroughTheSharedStore() async {
        let likes = LikesStore(writer: NoopLikeWriter())
        let viewModel = LibraryViewModel(
            catalog: StubCatalogFetcher(result: .success([sampleSong])),
            imageFetcher: NoopImageFetcher(),
            catalogCache: StubCatalogCache(),
            likes: likes
        )
        XCTAssertNil(viewModel.likeCount(for: sampleSong.id), "no number before the server answers")

        await viewModel.load()
        XCTAssertEqual(viewModel.likeCount(for: sampleSong.id), 100)

        likes.toggle(songID: sampleSong.id) // a like made elsewhere, e.g. in Reels
        XCTAssertEqual(viewModel.likeCount(for: sampleSong.id), 101)
    }

    func testLoadFailureWithNoCachePreservesEmptySongsAndMarksFailed() async {
        let viewModel = LibraryViewModel(
            catalog: StubCatalogFetcher(result: .failure(URLError(.networkConnectionLost))),
            imageFetcher: NoopImageFetcher(),
            catalogCache: StubCatalogCache(),
            likes: LikesStore(writer: NoopLikeWriter())
        )

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .failed)
        XCTAssertEqual(viewModel.songs, [])
    }

    /// The non-negotiable cold-start requirement: a cached catalog from a prior launch must be
    /// on screen immediately, before the network refresh has even resolved — not after.
    func testCachedCatalogIsShownImmediatelyBeforeNetworkResolves() async {
        let fetcher = GatedCatalogFetcher(result: .success([sampleSong]))
        let viewModel = LibraryViewModel(
            catalog: fetcher,
            imageFetcher: NoopImageFetcher(),
            catalogCache: StubCatalogCache(cached: [staleSong]),
            likes: LikesStore(writer: NoopLikeWriter())
        )

        let loadTask = Task { await viewModel.load() }
        // Give `load()` a chance to run its synchronous cache-hydration step and reach the
        // `await` inside `fetchCatalog()`, without waiting for the network fetch to resolve.
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.songs, [staleSong], "the cached catalog must render before any network round-trip completes")

        fetcher.release()
        await loadTask.value

        XCTAssertEqual(viewModel.songs, [sampleSong], "the background refresh should still replace the stale cache once it resolves")
    }

    /// A failed refresh must never regress an already-visible cached list back to an error
    /// screen — that would be worse than just leaving the stale (but real) data on screen.
    func testFailedRefreshKeepsShowingCachedCatalogInsteadOfFailing() async {
        let viewModel = LibraryViewModel(
            catalog: StubCatalogFetcher(result: .failure(URLError(.networkConnectionLost))),
            imageFetcher: NoopImageFetcher(),
            catalogCache: StubCatalogCache(cached: [staleSong]),
            likes: LikesStore(writer: NoopLikeWriter())
        )

        await viewModel.load()

        XCTAssertEqual(viewModel.loadState, .loaded)
        XCTAssertEqual(viewModel.songs, [staleSong])
    }
}
