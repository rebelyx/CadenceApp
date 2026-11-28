import CoreDomain
import Foundation
import XCTest
@testable import CoreNetworking

/// End-to-end through the real pieces: URLSession -> SimulatedCDNURLProtocol -> WAVFileSlicer
/// reading the bundled fixture. No mocking below URLSession itself.
final class RemoteChunkStreamerIntegrationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        SimulatedCDNRegistry.shared.conditions = .none
        SimulatedCDNRegistry.shared.chunkDuration = 1.0
    }

    private func registerFixture() throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "tiny", withExtension: "wav"))
        let songID = "integration-\(UUID().uuidString)"
        SimulatedCDNRegistry.shared.register(songID: songID, fileURL: url)
        return songID
    }

    func testFetchDescriptorMatchesTheFixtureFormat() async throws {
        let songID = try registerFixture()
        let streamer = RemoteChunkStreamer(session: SimulatedCDNRegistry.makeSimulatedSession())

        let descriptor = try await streamer.fetchDescriptor(songID: songID)

        XCTAssertEqual(descriptor.sampleRate, 8_000)
        XCTAssertEqual(descriptor.channelCount, 1)
        XCTAssertEqual(descriptor.chunkCount, 3)
    }

    func testFetchChunkReturnsTheExpectedByteCount() async throws {
        let songID = try registerFixture()
        let streamer = RemoteChunkStreamer(session: SimulatedCDNRegistry.makeSimulatedSession())
        let descriptor = try await streamer.fetchDescriptor(songID: songID)

        let chunk = try await streamer.fetchChunk(songID: songID, index: 0)

        let expectedBytes = Int(descriptor.framesPerChunk) * Int(descriptor.channelCount) * Int(descriptor.bitsPerSample / 8)
        XCTAssertEqual(chunk.count, expectedBytes)
    }

    func testInjectedFailureRateEventuallyErrors() async throws {
        let songID = try registerFixture()
        SimulatedCDNRegistry.shared.conditions = WeakNetworkConditions(failureRate: 1.0)
        let streamer = RemoteChunkStreamer(session: SimulatedCDNRegistry.makeSimulatedSession())

        do {
            _ = try await streamer.fetchChunk(songID: songID, index: 0)
            XCTFail("expected a simulated failure with failureRate 1.0")
        } catch {
            // any error is fine — we're only proving the injected fault actually fires
        }
    }
}
