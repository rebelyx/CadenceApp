import Foundation

/// Byte-cache seam shared by the audio-chunk LRU and the image/metadata LRU. Never exposed to
/// Feature layers directly — Feature code only talks to fetching protocols
/// whose concrete implementations consult a cache before hitting the network.
///
/// **Cache 概念 / Why a protocol here, not just "use `LRUChunkCache` directly"**: 这是经典的
/// "cache-then-network" 装饰器模式的接缝——`data(forKey:)` 命中就直接返回，不命中才真的发网络
/// 请求，请求回来再 `store` 一份。协议本身完全不关心"怎么淘汰旧数据"，具体策略（`LRUChunkCache` 用的
/// Least-Recently-Used：满了就先扔最久没被访问过的那条）留给实现类；这样 `CachingChunkStreamer`/
/// `CachingImageFetcher`（`ImageFetching.swift`）这两个装饰器可以完全不知道底下到底是 LRU、还是
/// 别的淘汰算法（LFU、TTL 过期……），只要满足"能存能取"这一个接口就行——这正是"面向接口编程"
/// 在缓存这个具体场景下的样子。
public protocol ChunkCaching: Sendable {
    func data(forKey key: String) -> Data?
    func store(_ data: Data, forKey key: String)
}
