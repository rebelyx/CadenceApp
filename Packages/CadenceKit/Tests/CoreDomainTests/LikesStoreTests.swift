import Foundation
import XCTest
@testable import CoreDomain

/// A stand-in backend for one song: applies like/unlike the way the real endpoint does
/// (target state, idempotent), with a per-request delay and failure plan. Records the order in
/// which requests were *applied*, which is what the server ends up believing.
private actor FakeLikeServer: LikeWriting {
    private(set) var likeCount: Int
    private(set) var isLiked = false
    private(set) var appliedRequests: [Bool] = []
    private(set) var receivedRequestCount = 0
    private let delayForRequest: @Sendable (Int) -> Duration
    private let shouldFailRequest: @Sendable (Int) -> Bool

    init(
        likeCount: Int,
        delayForRequest: @escaping @Sendable (Int) -> Duration = { _ in .zero },
        shouldFailRequest: @escaping @Sendable (Int) -> Bool = { _ in false }
    ) {
        self.likeCount = likeCount
        self.delayForRequest = delayForRequest
        self.shouldFailRequest = shouldFailRequest
    }

    func setLiked(_ target: Bool, songID: String) async throws {
        let index = receivedRequestCount
        receivedRequestCount += 1
        try await Task.sleep(for: delayForRequest(index))
        if shouldFailRequest(index) { throw URLError(.networkConnectionLost) }
        appliedRequests.append(target)
        if target != isLiked {
            isLiked = target
            likeCount += target ? 1 : -1
        }
    }
}

private func item(_ songID: String, likeCount: Int, isLiked: Bool = false) -> CatalogItem {
    CatalogItem(
        song: Song(id: songID, title: "T", artist: "A", coverURL: nil, streamURL: URL(string: "cadence-cdn://\(songID)")!),
        stats: SongStats(likeCount: likeCount),
        viewer: SongViewerState(isLiked: isLiked)
    )
}

@MainActor
final class LikesStoreTests: XCTestCase {
    func testToggleIsOptimisticAndCountsBothWays() async {
        let server = FakeLikeServer(likeCount: 100)
        let store = LikesStore(writer: server)
        store.ingest([item("s", likeCount: 100)], snapshot: store.snapshotToken())

        XCTAssertEqual(store.toggle(songID: "s"), true)
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 101, isLiked: true), "changes before the request completes")
        XCTAssertEqual(store.toggle(songID: "s"), false)
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 100, isLiked: false))

        await store.waitForPendingWrites()
        let applied = await server.appliedRequests
        XCTAssertEqual(applied, [true, false], "one request per change, each carrying the target state")
    }

    func testToggleBeforeTheServerAnsweredDoesNothing() {
        let store = LikesStore(writer: FakeLikeServer(likeCount: 0))
        XCTAssertNil(store.toggle(songID: "unknown"))
        XCTAssertNil(store.entry(for: "unknown"))
    }

    /// Four quick toggles: the first request is slow. If requests for one song ran
    /// concurrently, the three fast ones would reach the server first and the slow `PUT` would
    /// land last, leaving the server "liked" while the screen says "not liked".
    func testRapidTogglesReachTheServerInTheUsersOrder() async {
        let server = FakeLikeServer(likeCount: 100, delayForRequest: { $0 == 0 ? .milliseconds(150) : .zero })
        let store = LikesStore(writer: server)
        store.ingest([item("s", likeCount: 100)], snapshot: store.snapshotToken())

        for _ in 0..<4 { store.toggle(songID: "s") }
        await store.waitForPendingWrites()

        let applied = await server.appliedRequests
        let serverLiked = await server.isLiked
        let serverCount = await server.likeCount
        XCTAssertEqual(applied, [true, false, true, false])
        XCTAssertFalse(serverLiked)
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: serverCount, isLiked: serverLiked))
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 100, isLiked: false))
    }

    func testFailedLikeRollsBackToTheServerState() async {
        let store = LikesStore(writer: FakeLikeServer(likeCount: 100, shouldFailRequest: { _ in true }))
        store.ingest([item("s", likeCount: 100)], snapshot: store.snapshotToken())

        store.toggle(songID: "s")
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 101, isLiked: true))
        await store.waitForPendingWrites()

        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 100, isLiked: false))
    }

    /// The first request fails slowly while the user has already made a newer choice. Its
    /// failure must not flip the screen back while the newer request is still pending.
    func testAnEarlierFailureDoesNotOverwriteANewerChoice() async {
        let server = FakeLikeServer(
            likeCount: 100,
            delayForRequest: { $0 == 1 ? .milliseconds(200) : .milliseconds(50) },
            shouldFailRequest: { $0 == 0 }
        )
        let store = LikesStore(writer: server)
        store.ingest([item("s", likeCount: 100)], snapshot: store.snapshotToken())

        store.toggle(songID: "s") // like — will fail
        store.toggle(songID: "s") // unlike — slow, succeeds
        store.toggle(songID: "s") // like again — succeeds

        try? await Task.sleep(for: .milliseconds(120)) // request 0 has failed, request 1 is in flight
        XCTAssertEqual(store.entry(for: "s")?.isLiked, true, "still showing the user's latest choice")

        await store.waitForPendingWrites()
        let serverLiked = await server.isLiked
        let serverCount = await server.likeCount
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: serverCount, isLiked: serverLiked))
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 101, isLiked: true))
    }

    /// Done item "failure rate 50%: the final state always matches the server", as a property:
    /// many random toggle bursts against a server that drops half the requests.
    func testWithHalfTheRequestsFailingTheScreenEndsAtTheServerState() async {
        for round in 0..<30 {
            let server = FakeLikeServer(
                likeCount: 500,
                delayForRequest: { _ in .milliseconds(Int.random(in: 0...5)) },
                shouldFailRequest: { _ in Bool.random() }
            )
            let store = LikesStore(writer: server)
            store.ingest([item("s", likeCount: 500)], snapshot: store.snapshotToken())

            for _ in 0..<Int.random(in: 1...6) { store.toggle(songID: "s") }
            await store.waitForPendingWrites()

            let serverLiked = await server.isLiked
            let serverCount = await server.likeCount
            XCTAssertEqual(store.entry(for: "s"), .init(likeCount: serverCount, isLiked: serverLiked), "round \(round)")
        }
    }

    /// A catalog request sent before a like, answered after the like has already completed,
    /// carries the pre-like numbers. Nothing is pending by then, so "skip songs with a write in
    /// flight" alone would let it undo the like.
    func testASnapshotRequestedBeforeAWriteNeverOverwritesIt() async {
        let store = LikesStore(writer: FakeLikeServer(likeCount: 100))
        store.ingest([item("s", likeCount: 100)], snapshot: store.snapshotToken())

        let tokenBeforeLike = store.snapshotToken() // catalog request goes out
        store.toggle(songID: "s")                    // user likes; the write completes
        await store.waitForPendingWrites()
        store.ingest([item("s", likeCount: 100, isLiked: false)], snapshot: tokenBeforeLike) // stale response lands

        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 101, isLiked: true))

        // A request sent after the write is fresh and is applied.
        store.ingest([item("s", likeCount: 205, isLiked: true)], snapshot: store.snapshotToken())
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 205, isLiked: true))
    }

    /// A catalog refresh that arrives while a write is in flight carries numbers from before
    /// that write; it must not undo the optimistic change.
    func testRefreshDuringAPendingWriteIsIgnoredForThatSong() async {
        let server = FakeLikeServer(likeCount: 100, delayForRequest: { _ in .milliseconds(100) })
        let store = LikesStore(writer: server)
        store.ingest([item("s", likeCount: 100), item("t", likeCount: 7)], snapshot: store.snapshotToken())

        store.toggle(songID: "s")
        store.ingest([item("s", likeCount: 100), item("t", likeCount: 8)], snapshot: store.snapshotToken())

        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 101, isLiked: true))
        XCTAssertEqual(store.entry(for: "t")?.likeCount, 8, "songs without pending writes still take the refresh")
        await store.waitForPendingWrites()
        XCTAssertEqual(store.entry(for: "s"), .init(likeCount: 101, isLiked: true))
    }
}
