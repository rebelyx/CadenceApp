import CoreDomain
import Foundation
import XCTest
@testable import CoreCache

final class DiskSongCatalogCacheTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    func testReturnsNilWhenNothingCachedYet() {
        let cache = DiskSongCatalogCache(directory: tempDirectory)

        XCTAssertNil(cache.loadCachedCatalog())
    }

    func testStoreThenLoadRoundTrips() {
        let cache = DiskSongCatalogCache(directory: tempDirectory)
        let songs = [
            Song(id: "song1", title: "Test", artist: "Artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://song1")!),
        ]

        cache.store(songs)

        XCTAssertEqual(cache.loadCachedCatalog(), songs)
    }

    func testLatestStoreOverwritesPrevious() {
        let cache = DiskSongCatalogCache(directory: tempDirectory)
        let first = [Song(id: "song1", title: "First", artist: "Artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://song1")!)]
        let second = [Song(id: "song2", title: "Second", artist: "Artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://song2")!)]

        cache.store(first)
        cache.store(second)

        XCTAssertEqual(cache.loadCachedCatalog(), second)
    }
}
