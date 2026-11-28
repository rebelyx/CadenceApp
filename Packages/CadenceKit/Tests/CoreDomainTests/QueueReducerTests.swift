import Foundation
import XCTest
@testable import CoreDomain

final class QueueReducerTests: XCTestCase {
    private func song(_ id: String) -> Song {
        Song(id: id, title: id, artist: "artist", coverURL: nil, streamURL: URL(string: "cadence-cdn://\(id)")!)
    }

    private func makeQueue(currentID: String? = "b") -> PlaybackQueue {
        var queue = PlaybackQueue()
        queue = QueueReducer.reduce(queue, .setSongs([song("a"), song("b"), song("c")], startingAt: currentID))
        return queue
    }

    // MARK: - Basic traversal

    func testSetSongsStartsAtTheRequestedSong() {
        let queue = makeQueue(currentID: "b")
        XCTAssertEqual(queue.currentSong?.id, "b")
        XCTAssertEqual(queue.currentIndex, 1)
    }

    func testSetSongsDefaultsToTheFirstSongWhenNoStartingIDGiven() {
        let queue = QueueReducer.reduce(PlaybackQueue(), .setSongs([song("a"), song("b")], startingAt: nil))
        XCTAssertEqual(queue.currentSong?.id, "a")
    }

    func testNextAdvancesByOne() {
        let queue = QueueReducer.reduce(makeQueue(currentID: "a"), .next)
        XCTAssertEqual(queue.currentSong?.id, "b")
    }

    func testPreviousGoesBackByOne() {
        let queue = QueueReducer.reduce(makeQueue(currentID: "b"), .previous)
        XCTAssertEqual(queue.currentSong?.id, "a")
    }

    // MARK: - Repeat modes at the boundary

    func testNextPastTheEndWithRepeatOffStopsPlayback() {
        var queue = makeQueue(currentID: "c")
        queue = QueueReducer.reduce(queue, .next)
        XCTAssertNil(queue.currentSong, "repeat is .off by default — running off the end means nothing is playing")
    }

    func testNextPastTheEndWithRepeatAllWrapsToTheStart() {
        var queue = makeQueue(currentID: "c")
        queue.repeatMode = .repeatAll
        queue = QueueReducer.reduce(queue, .next)
        XCTAssertEqual(queue.currentSong?.id, "a")
    }

    func testNextWithRepeatOneReplaysTheSameSong() {
        var queue = makeQueue(currentID: "b")
        queue.repeatMode = .repeatOne
        queue = QueueReducer.reduce(queue, .next)
        XCTAssertEqual(queue.currentSong?.id, "b")
    }

    // MARK: - The bug the doc calls out by name: index vs. ID after mutation

    func testMovingSongsAroundKeepsTheSameSongCurrentEvenThoughItsIndexChanged() {
        var queue = makeQueue(currentID: "b") // b is at index 1
        queue = QueueReducer.reduce(queue, .move(fromOffsets: [1], toOffset: 0)) // b moves to index 0
        XCTAssertEqual(queue.currentSong?.id, "b", "current song identity must survive a reorder")
        XCTAssertEqual(queue.currentIndex, 0, "currentIndex must be recomputed, not left pointing at the old slot")
    }

    func testRemovingTheCurrentlyPlayingSongAdvancesToItsSuccessor() {
        let queue = QueueReducer.reduce(makeQueue(currentID: "b"), .remove(id: "b"))
        XCTAssertEqual(queue.currentSong?.id, "c", "the song that slides into the removed slot becomes current")
    }

    func testRemovingTheLastSongWhileItIsCurrentFallsBackToTheNewLastSong() {
        let queue = QueueReducer.reduce(makeQueue(currentID: "c"), .remove(id: "c"))
        XCTAssertEqual(queue.currentSong?.id, "b")
    }

    func testRemovingTheOnlyRemainingSongLeavesTheQueueEmpty() {
        var queue = QueueReducer.reduce(PlaybackQueue(), .setSongs([song("a")], startingAt: "a"))
        queue = QueueReducer.reduce(queue, .remove(id: "a"))
        XCTAssertNil(queue.currentSong)
        XCTAssertTrue(queue.songs.isEmpty)
    }

    func testRemovingASongThatIsNotCurrentNeverMovesCurrent() {
        let queue = QueueReducer.reduce(makeQueue(currentID: "b"), .remove(id: "a"))
        XCTAssertEqual(queue.currentSong?.id, "b", "removing someone else's song must not disturb what's playing")
    }

    func testShuffleReordersWithoutChangingWhichSongIsCurrent() {
        let before = makeQueue(currentID: "b")
        let after = QueueReducer.reduce(before, .shuffle)
        XCTAssertEqual(after.currentSong?.id, "b")
        XCTAssertEqual(Set(after.songs.map(\.id)), Set(before.songs.map(\.id)))
    }

    func testSelectingASongNotInTheQueueIsIgnored() {
        let queue = QueueReducer.reduce(makeQueue(currentID: "b"), .selectSong(id: "not-in-queue"))
        XCTAssertEqual(queue.currentSong?.id, "b")
    }

    func testCycleRepeatModeGoesOffToAllToOneAndBackToOff() {
        var queue = PlaybackQueue()
        XCTAssertEqual(queue.repeatMode, .off)
        queue = QueueReducer.reduce(queue, .cycleRepeatMode)
        XCTAssertEqual(queue.repeatMode, .repeatAll)
        queue = QueueReducer.reduce(queue, .cycleRepeatMode)
        XCTAssertEqual(queue.repeatMode, .repeatOne)
        queue = QueueReducer.reduce(queue, .cycleRepeatMode)
        XCTAssertEqual(queue.repeatMode, .off)
    }
}
