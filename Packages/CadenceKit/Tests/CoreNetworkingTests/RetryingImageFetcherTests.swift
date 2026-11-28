import CoreDomain
import Foundation
import XCTest
@testable import CoreNetworking

private final class FailNTimesThenSucceedImageFetcher: ImageFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var remainingFailures: Int
    private var _attemptCount = 0
    let successData = Data([1, 2, 3])

    init(failuresBeforeSuccess: Int) {
        remainingFailures = failuresBeforeSuccess
    }

    var attemptCount: Int { lock.withLock { _attemptCount } }

    func fetchImageData(from url: URL) async throws -> Data {
        let shouldFail = lock.withLock { () -> Bool in
            _attemptCount += 1
            guard remainingFailures > 0 else { return false }
            remainingFailures -= 1
            return true
        }
        guard !shouldFail else { throw URLError(.networkConnectionLost) }
        return successData
    }
}

final class RetryingImageFetcherTests: XCTestCase {
    func testSucceedsAfterRetryingFailedFetch() async throws {
        let upstream = FailNTimesThenSucceedImageFetcher(failuresBeforeSuccess: 2)
        let retrying = RetryingImageFetcher(upstream: upstream, maxAttempts: 3, baseDelay: 0.01)

        let data = try await retrying.fetchImageData(from: URL(string: "cadence-cdn://covers/song1")!)

        XCTAssertEqual(data, upstream.successData)
        XCTAssertEqual(upstream.attemptCount, 3)
    }

    func testGivesUpAfterExhaustingMaxAttempts() async {
        let upstream = FailNTimesThenSucceedImageFetcher(failuresBeforeSuccess: 10)
        let retrying = RetryingImageFetcher(upstream: upstream, maxAttempts: 2, baseDelay: 0.01)

        do {
            _ = try await retrying.fetchImageData(from: URL(string: "cadence-cdn://covers/song1")!)
            XCTFail("expected fetchImageData to throw after exhausting retries")
        } catch {
            XCTAssertEqual(upstream.attemptCount, 2)
        }
    }
}
