import CoreDomain
import Foundation
import XCTest
@testable import CoreNetworking

private final class FailNTimesThenSucceedStreamer: ChunkStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var remainingFailures: Int
    private var _attemptCount = 0
    let successData = Data([9, 9, 9])

    init(failuresBeforeSuccess: Int) {
        remainingFailures = failuresBeforeSuccess
    }

    var attemptCount: Int { lock.withLock { _attemptCount } }

    let descriptor = StreamDescriptor(sampleRate: 8_000, channelCount: 1, bitsPerSample: 16, totalFrameCount: 8_000, framesPerChunk: 8_000)

    func fetchDescriptor(songID: String) async throws -> StreamDescriptor {
        try failIfScheduled()
        return descriptor
    }

    func fetchChunk(songID: String, index: Int) async throws -> Data {
        try failIfScheduled()
        return successData
    }

    private func failIfScheduled() throws {
        let shouldFail = lock.withLock { () -> Bool in
            _attemptCount += 1
            guard remainingFailures > 0 else { return false }
            remainingFailures -= 1
            return true
        }
        guard !shouldFail else { throw URLError(.networkConnectionLost) }
    }
}

final class RetryingChunkStreamerTests: XCTestCase {
    func testSucceedsAfterRetryingFailedChunk() async throws {
        let upstream = FailNTimesThenSucceedStreamer(failuresBeforeSuccess: 2)
        let retrying = RetryingChunkStreamer(upstream: upstream, maxAttempts: 3, baseDelay: 0.01)

        let data = try await retrying.fetchChunk(songID: "song1", index: 0)

        XCTAssertEqual(data, upstream.successData)
        XCTAssertEqual(upstream.attemptCount, 3)
    }

    func testGivesUpAfterExhaustingMaxAttempts() async {
        let upstream = FailNTimesThenSucceedStreamer(failuresBeforeSuccess: 10)
        let retrying = RetryingChunkStreamer(upstream: upstream, maxAttempts: 2, baseDelay: 0.01)

        do {
            _ = try await retrying.fetchChunk(songID: "song1", index: 0)
            XCTFail("expected fetchChunk to throw after exhausting retries")
        } catch {
            XCTAssertEqual(upstream.attemptCount, 2)
        }
    }

    /// The descriptor goes over the same lossy network as the chunks; it used to pass straight
    /// through, so one dropped request meant the song never started.
    func testRetriesFailedDescriptorFetch() async throws {
        let upstream = FailNTimesThenSucceedStreamer(failuresBeforeSuccess: 1)
        let retrying = RetryingChunkStreamer(upstream: upstream, maxAttempts: 3, baseDelay: 0.01)

        let descriptor = try await retrying.fetchDescriptor(songID: "song1")

        XCTAssertEqual(descriptor, upstream.descriptor)
        XCTAssertEqual(upstream.attemptCount, 2)
    }
}
