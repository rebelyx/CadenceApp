#if os(iOS)
import AVFoundation
import CoreDomain
import XCTest
@testable import CoreAudioEngine

/// Exercises the AVAudioSession interruption contract without needing a real phone call:
/// post the same notification iOS would post, and assert the resulting PlaybackState.
/// Needs a real audio output device — if the host has none (e.g. a headless CI runner),
/// engine.start() never produces a "playing" state and the test skips rather than hangs.
@MainActor
final class InterruptionHandlingTests: XCTestCase {
    private func loadedPlayer() async throws -> AVEngineAudioPlayer {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "test-tone", withExtension: "wav"))
        let player = AVEngineAudioPlayer()
        try await player.load(url: url)
        return player
    }

    /// XCTestExpectation's async waiters (`fulfillment(of:)`/`wait(for:)`) have some sharp
    /// overload edges on this toolchain — a hand-rolled poll sidesteps that entirely and stays
    /// just as bounded.
    private func waitUntil(timeout: TimeInterval, _ predicate: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() {
            if Date() >= deadline { return predicate() }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    func testInterruptionBeginPausesAndEndWithShouldResumeResumes() async throws {
        let player = try await loadedPlayer()

        var sawPlaying = false
        var sawPaused = false
        var sawResumed = false

        let observation = Task {
            for await state in player.statesStream {
                if state.isPlaying, !sawPlaying {
                    sawPlaying = true
                } else if !state.isPlaying, sawPlaying, !sawPaused {
                    sawPaused = true
                } else if state.isPlaying, sawPaused {
                    sawResumed = true
                }
            }
        }
        defer { observation.cancel() }

        player.play()
        guard await waitUntil(timeout: 3, { sawPlaying }) else {
            throw XCTSkip("No audio output device in this environment — engine.start() never produced a playing state.")
        }

        postInterruption(type: .began)
        let paused = await waitUntil(timeout: 3) { sawPaused }
        XCTAssertTrue(paused, "expected playback to pause after interruption began")

        postInterruption(type: .ended, options: .shouldResume)
        let resumed = await waitUntil(timeout: 3) { sawResumed }
        XCTAssertTrue(resumed, "expected playback to resume after interruption ended with shouldResume")
    }

    private func postInterruption(type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions = []) {
        var userInfo: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: type.rawValue]
        if type == .ended {
            userInfo[AVAudioSessionInterruptionOptionKey] = options.rawValue
        }
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: userInfo
        )
    }
}
#endif
