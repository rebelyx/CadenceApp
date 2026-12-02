import CoreDomain
import Foundation
import XCTest
@testable import CoreNetworking

/// The mock backend end to end: URLSession -> SimulatedCDNURLProtocol -> SimulatedCDNRegistry.
final class LikeEndpointIntegrationTests: XCTestCase {
    private let songs = (1...5).map {
        Song(id: "like-song\($0)", title: "T", artist: "A", coverURL: nil, streamURL: URL(string: "cadence-cdn://like-song\($0)")!)
    }

    override func setUp() {
        super.setUp()
        SimulatedCDNRegistry.shared.conditions = .none
        SimulatedCDNRegistry.shared.registerCatalog(songs)
    }

    func testCatalogCarriesTheThreeLayersAndStableCountsInRange() async throws {
        let fetcher = RemoteSongCatalogFetcher(session: SimulatedCDNRegistry.makeSimulatedSession())

        let first = try await fetcher.fetchCatalog()
        let second = try await fetcher.fetchCatalog()

        XCTAssertEqual(first.map(\.song), songs)
        XCTAssertTrue(first.allSatisfy { (10...1000).contains($0.stats.likeCount) })
        XCTAssertTrue(first.allSatisfy { !$0.viewer.isLiked }, "nothing is liked at launch")
        XCTAssertEqual(first, second, "refetching within a launch never re-randomizes")
    }

    func testPutAndDeleteSetTheTargetStateIdempotently() async throws {
        let writer = RemoteLikeWriter(session: SimulatedCDNRegistry.makeSimulatedSession())
        let songID = songs[0].id
        let initial = try XCTUnwrap(SimulatedCDNRegistry.shared.likeState(songID: songID)).likeCount

        try await writer.setLiked(true, songID: songID)
        try await writer.setLiked(true, songID: songID) // a retry of the same request
        XCTAssertEqual(SimulatedCDNRegistry.shared.likeState(songID: songID)?.likeCount, initial + 1)
        XCTAssertEqual(SimulatedCDNRegistry.shared.likeState(songID: songID)?.isLiked, true)

        try await writer.setLiked(false, songID: songID)
        XCTAssertEqual(SimulatedCDNRegistry.shared.likeState(songID: songID)?.likeCount, initial)
        XCTAssertEqual(SimulatedCDNRegistry.shared.likeState(songID: songID)?.isLiked, false)

        let fetched = try await RemoteSongCatalogFetcher(session: SimulatedCDNRegistry.makeSimulatedSession()).fetchCatalog()
        XCTAssertEqual(fetched.first { $0.song.id == songID }?.stats.likeCount, initial, "the catalog reflects writes")
    }

    func testAFailedRequestLeavesTheServerUntouched() async throws {
        SimulatedCDNRegistry.shared.conditions = WeakNetworkConditions(failureRate: 1.0)
        let writer = RemoteLikeWriter(session: SimulatedCDNRegistry.makeSimulatedSession())
        let songID = songs[1].id
        let before = try XCTUnwrap(SimulatedCDNRegistry.shared.likeState(songID: songID))

        do {
            try await writer.setLiked(true, songID: songID)
            XCTFail("expected a simulated failure with failureRate 1.0")
        } catch {}

        let after = try XCTUnwrap(SimulatedCDNRegistry.shared.likeState(songID: songID))
        XCTAssertEqual(after.likeCount, before.likeCount)
        XCTAssertEqual(after.isLiked, before.isLiked)
    }

    func testUnknownSongIs404() async {
        let writer = RemoteLikeWriter(session: SimulatedCDNRegistry.makeSimulatedSession())
        do {
            try await writer.setLiked(true, songID: "no-such-song")
            XCTFail("expected 404")
        } catch {}
    }
}
