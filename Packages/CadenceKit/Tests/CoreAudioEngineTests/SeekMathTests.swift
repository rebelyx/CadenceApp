import XCTest
@testable import CoreAudioEngine

final class SeekMathTests: XCTestCase {
    func testFramePositionScalesByTimeAndSampleRate() {
        let frame = AVEngineAudioPlayer.framePosition(forTime: 2.0, sampleRate: 44_100)
        XCTAssertEqual(frame, 88_200)
    }

    func testFramePositionClampsNegativeTimeToZero() {
        let frame = AVEngineAudioPlayer.framePosition(forTime: -5, sampleRate: 44_100)
        XCTAssertEqual(frame, 0)
    }
}
