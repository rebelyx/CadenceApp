import CoreDomain
import Foundation
import XCTest
@testable import CoreNetworking

private final class FailNTimesThenSucceedCatalogFetcher: SongCatalogFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var remainingFailures: Int
    private var _attemptCount = 0
    let successItems = [CatalogItem(
        song: Song(id: "song1", title: "Test Song", artist: "Test Artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://song1")!),
        stats: SongStats(likeCount: 42),
        viewer: SongViewerState(isLiked: false)
    )]

    init(failuresBeforeSuccess: Int) {
        remainingFailures = failuresBeforeSuccess
    }

    var attemptCount: Int { lock.withLock { _attemptCount } }

    func fetchCatalog() async throws -> [CatalogItem] {
        let shouldFail = lock.withLock { () -> Bool in
            _attemptCount += 1
            guard remainingFailures > 0 else { return false }
            remainingFailures -= 1
            return true
        }
        guard !shouldFail else { throw URLError(.networkConnectionLost) }
        return successItems
    }
}

final class RetryingSongCatalogFetcherTests: XCTestCase {
    func testSucceedsAfterRetryingFailedFetch() async throws {
        let upstream = FailNTimesThenSucceedCatalogFetcher(failuresBeforeSuccess: 2)
        let retrying = RetryingSongCatalogFetcher(upstream: upstream, maxAttempts: 3, baseDelay: 0.01)

        let items = try await retrying.fetchCatalog()

        XCTAssertEqual(items, upstream.successItems)
        XCTAssertEqual(upstream.attemptCount, 3)
    }

    func testGivesUpAfterExhaustingMaxAttempts() async {
        let upstream = FailNTimesThenSucceedCatalogFetcher(failuresBeforeSuccess: 10)
        let retrying = RetryingSongCatalogFetcher(upstream: upstream, maxAttempts: 2, baseDelay: 0.01)

        do {
            _ = try await retrying.fetchCatalog()
            XCTFail("expected fetchCatalog to throw after exhausting retries")
        } catch {
            XCTAssertEqual(upstream.attemptCount, 2)
        }
    }
}
