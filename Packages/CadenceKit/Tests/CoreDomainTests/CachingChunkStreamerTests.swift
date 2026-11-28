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

private final class FakeStreamer: ChunkStreaming, @unchecked Sendable {
    private(set) var fetchChunkCallCount = 0
    var chunkToReturn = Data([1, 2, 3])

    func fetchDescriptor(songID: String) async throws -> StreamDescriptor {
        StreamDescriptor(sampleRate: 44_100, channelCount: 2, bitsPerSample: 16, totalFrameCount: 44_100, framesPerChunk: 44_100)
    }

    func fetchChunk(songID: String, index: Int) async throws -> Data {
        fetchChunkCallCount += 1
        return chunkToReturn
    }
}

final class CachingChunkStreamerTests: XCTestCase {
    func testCacheHitNeverCallsTheUpstreamStreamer() async throws {
        let cache = FakeCache()
        let upstream = FakeStreamer()
        cache.store(Data([7, 7, 7]), forKey: "song1:0")
        let sut = CachingChunkStreamer(cache: cache, upstream: upstream)

        let result = try await sut.fetchChunk(songID: "song1", index: 0)

        XCTAssertEqual(result, Data([7, 7, 7]))
        XCTAssertEqual(upstream.fetchChunkCallCount, 0)
    }

    func testCacheMissFetchesFromUpstreamAndWritesBack() async throws {
        let cache = FakeCache()
        let upstream = FakeStreamer()
        let sut = CachingChunkStreamer(cache: cache, upstream: upstream)

        let result = try await sut.fetchChunk(songID: "song1", index: 3)

        XCTAssertEqual(result, upstream.chunkToReturn)
        XCTAssertEqual(upstream.fetchChunkCallCount, 1)
        XCTAssertEqual(cache.storeCallCount, 1)
        XCTAssertEqual(cache.data(forKey: "song1:3"), upstream.chunkToReturn)
    }
}
