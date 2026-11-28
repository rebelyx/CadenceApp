import CoreDomain
import Foundation

/// Fixed-capacity LRU: evicts the least-recently-used entry once `capacity` is exceeded.
/// `NSLock`-guarded — chunk fetches happen concurrently from CoreAudioEngine's prefetch window.
///
/// **LRU 概念 / How "Least Recently Used" eviction actually works here**: 核心想法是"内存有限，
/// 装不下所有数据时，先扔最久没被用过的那个"——`usageOrder` 就是按"多久没被访问"排的一个队列，
/// 数组头部（`usageOrder.first`）永远是最久没被摸过的 key。每次 `data(forKey:)` 命中、或者
/// `store` 写入新数据，都会调用 `touch(_:)` 把这个 key 挪到数组末尾（"刚刚被用过，重新排到队尾，
/// 离被淘汰最远"）；`store` 发现 `storage.count >= capacity` 时，直接淘汰 `usageOrder.first`——
/// 这就是"最近最少使用"名字的由来。跟字典本身的哈希表 O(1) 查找配合，`touch` 的"移除再插入末尾"
/// 是这里唯一的 O(n) 操作（`firstIndex(of:)` 要线性扫）——对这个 App 的容量（24/40 条）来说完全
/// 无感，真要优化到 O(1) 会换成"双向链表 + 哈希表"这套教科书 LRU 的经典实现，这里为了代码量小、
/// 好读，选择了牺牲一点常数因子。
public final class LRUChunkCache: ChunkCaching, @unchecked Sendable {
    private let capacity: Int
    private let lock = NSLock()
    private var storage: [String: Data] = [:]
    private var usageOrder: [String] = [] // least-recently-used first

    public init(capacity: Int = 24) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    public func data(forKey key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    public func store(_ data: Data, forKey key: String) {
        lock.lock()
        defer { lock.unlock() }
        if storage[key] == nil, storage.count >= capacity, let leastRecentlyUsed = usageOrder.first {
            storage.removeValue(forKey: leastRecentlyUsed)
            usageOrder.removeFirst()
        }
        storage[key] = data
        touch(key)
    }

    /// Callers hold `lock` already.
    private func touch(_ key: String) {
        if let existingIndex = usageOrder.firstIndex(of: key) {
            usageOrder.remove(at: existingIndex)
        }
        usageOrder.append(key)
    }
}
