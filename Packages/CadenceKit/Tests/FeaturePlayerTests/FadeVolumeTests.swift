import XCTest
@testable import FeaturePlayer

final class FadeVolumeTests: XCTestCase {
    func testProgressZeroReturnsTheStartVolume() {
        XCTAssertEqual(PlayerViewModel.fadeVolume(from: 1, to: 0, progress: 0), 1)
    }

    func testProgressOneReturnsTheEndVolume() {
        XCTAssertEqual(PlayerViewModel.fadeVolume(from: 1, to: 0, progress: 1), 0)
    }

    func testProgressHalfwayIsTheMidpoint() {
        XCTAssertEqual(PlayerViewModel.fadeVolume(from: 0, to: 1, progress: 0.5), 0.5)
    }

    func testProgressIsClampedBelowZero() {
        XCTAssertEqual(PlayerViewModel.fadeVolume(from: 0, to: 1, progress: -1), 0)
    }

    func testProgressIsClampedAboveOne() {
        XCTAssertEqual(PlayerViewModel.fadeVolume(from: 0, to: 1, progress: 2), 1)
    }
}
