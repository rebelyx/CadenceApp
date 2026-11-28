import Foundation
import XCTest
@testable import CoreDomain

private final class FakeCache: ChunkCaching, @unchecked Sendable {
    private var storage: [String: Data] = [:]
    private(set) var storeCallCount = 0

    func data(forKey key: String) -> Data? { storage[key] }

    func store(_ data: Data, forKey key: String) {
        storeCallCount += 1
        storage[key] = data
    }
}

private final class FakeImageFetcher: ImageFetching, @unchecked Sendable {
    private(set) var fetchCallCount = 0
    var dataToReturn = Data([4, 5, 6])

    func fetchImageData(from url: URL) async throws -> Data {
        fetchCallCount += 1
        return dataToReturn
    }
}

final class CachingImageFetcherTests: XCTestCase {
    private let url = URL(string: "cadence-cdn://covers/song1")!

    func testCacheHitNeverCallsTheUpstreamFetcher() async throws {
        let cache = FakeCache()
        let upstream = FakeImageFetcher()
        cache.store(Data([1, 2, 3]), forKey: url.absoluteString)
        let sut = CachingImageFetcher(cache: cache, upstream: upstream)

        let result = try await sut.fetchImageData(from: url)

        XCTAssertEqual(result, Data([1, 2, 3]))
        XCTAssertEqual(upstream.fetchCallCount, 0)
    }

    func testCacheMissFetchesFromUpstreamAndWritesBack() async throws {
        let cache = FakeCache()
        let upstream = FakeImageFetcher()
        let sut = CachingImageFetcher(cache: cache, upstream: upstream)

        let result = try await sut.fetchImageData(from: url)

        XCTAssertEqual(result, upstream.dataToReturn)
        XCTAssertEqual(upstream.fetchCallCount, 1)
        XCTAssertEqual(cache.storeCallCount, 1)
        XCTAssertEqual(cache.data(forKey: url.absoluteString), upstream.dataToReturn)
    }
}
