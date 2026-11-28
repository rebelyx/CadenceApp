import Foundation
import XCTest
@testable import CoreDomain

final class SongTests: XCTestCase {
    func testSongCanBeConstructed() {
        let song = Song(id: "1", title: "Test", artist: "Artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://1")!)
        XCTAssertEqual(song.id, "1")
    }
}
