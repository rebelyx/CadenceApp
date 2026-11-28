import Foundation
import XCTest
@testable import CoreCache

final class LRUChunkCacheTests: XCTestCase {
    func testStoreThenFetchReturnsTheSameData() {
        let cache = LRUChunkCache(capacity: 4)
        cache.store(Data([1, 2, 3]), forKey: "a")
        XCTAssertEqual(cache.data(forKey: "a"), Data([1, 2, 3]))
    }

    func testMissingKeyReturnsNil() {
        let cache = LRUChunkCache(capacity: 4)
        XCTAssertNil(cache.data(forKey: "missing"))
    }

    func testEvictsLeastRecentlyUsedOnceOverCapacity() {
        let cache = LRUChunkCache(capacity: 2)
        cache.store(Data([1]), forKey: "a")
        cache.store(Data([2]), forKey: "b")
        cache.store(Data([3]), forKey: "c") // capacity 2 — "a" is the least recently used

        XCTAssertNil(cache.data(forKey: "a"))
        XCTAssertEqual(cache.data(forKey: "b"), Data([2]))
        XCTAssertEqual(cache.data(forKey: "c"), Data([3]))
    }

    func testAccessingAnEntryProtectsItFromEviction() {
        let cache = LRUChunkCache(capacity: 2)
        cache.store(Data([1]), forKey: "a")
        cache.store(Data([2]), forKey: "b")
        _ = cache.data(forKey: "a") // "a" is now more-recently-used than "b"
        cache.store(Data([3]), forKey: "c") // should evict "b", not "a"

        XCTAssertEqual(cache.data(forKey: "a"), Data([1]))
        XCTAssertNil(cache.data(forKey: "b"))
        XCTAssertEqual(cache.data(forKey: "c"), Data([3]))
    }

    func testRestoringAnExistingKeyUpdatesItsValueWithoutEvicting() {
        let cache = LRUChunkCache(capacity: 2)
        cache.store(Data([1]), forKey: "a")
        cache.store(Data([2]), forKey: "b")
        cache.store(Data([99]), forKey: "a")

        XCTAssertEqual(cache.data(forKey: "a"), Data([99]))
        XCTAssertEqual(cache.data(forKey: "b"), Data([2]))
    }
}
