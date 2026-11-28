import Foundation

/// Seam between CoreAudioEngine and CoreNetworking — implemented by a real URLSession-backed
/// fetcher, faked in tests so chunk-scheduling logic never needs a network.
///
/// **Chunk 概念 / What a "chunk" is and why streaming needs them**: 一整首歌的 PCM 数据可能有
/// 几十 MB，"chunk streaming" 就是把它切成一段段（这里按 `framesPerChunk` 切，约 1 秒一段）分别
/// 下载、分别播放，而不是等整个文件下载完才能开始出声。好处有三个：(1) 冷启动延迟只取决于"下载
/// 第 0 段"这么久，不取决于整首歌多长；(2) 内存峰值只跟"同时缓存几段"成正比，跟整首歌长度无关
/// （对比 `AVEngineAudioPlayer` 用 `AVAudioFile` 整文件读取的方式）；(3) seek 可以只补下载
/// 目标附近那几段，不用重新拉整个文件。这也是 Spotify/YouTube Music 这类真实流媒体 App 的标准
/// 做法——`StreamDescriptor.chunkCount`/`frameRange(forChunk:)` 就是"这首歌一共切成几段、第 N
/// 段对应源文件里哪个字节区间"这套元数据。
public protocol ChunkStreaming: Sendable {
    func fetchDescriptor(songID: String) async throws -> StreamDescriptor
    func fetchChunk(songID: String, index: Int) async throws -> Data
}

/// The format/size metadata a `ChunkStreaming` conformer returns before any audio bytes — what
/// `StreamingAudioEnginePlayer` needs to build an `AVAudioFormat` and know how many chunks to ask
/// for.
public struct StreamDescriptor: Sendable, Equatable, Codable {
    public let sampleRate: Double
    public let channelCount: UInt32
    public let bitsPerSample: UInt32
    public let totalFrameCount: Int64
    public let framesPerChunk: Int64

    public init(sampleRate: Double, channelCount: UInt32, bitsPerSample: UInt32, totalFrameCount: Int64, framesPerChunk: Int64) {
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.bitsPerSample = bitsPerSample
        self.totalFrameCount = totalFrameCount
        self.framesPerChunk = framesPerChunk
    }

    public var chunkCount: Int {
        Int((totalFrameCount + framesPerChunk - 1) / framesPerChunk)
    }

    public func frameRange(forChunk index: Int) -> Range<Int64> {
        let start = Int64(index) * framesPerChunk
        let end = min(start + framesPerChunk, totalFrameCount)
        return start..<max(start, end)
    }
}

/// Cache-then-network decorator. Lives here (not in the App target) because it only touches
/// CoreDomain protocols — no AVFoundation, no URLSession — so it's testable with two fakes and
/// keeps CoreCache/CoreNetworking as siblings that never depend on each other (see the
/// architecture ADR, `docs/adr/0001-architecture-overview.md`).
public final class CachingChunkStreamer: ChunkStreaming {
    private let cache: any ChunkCaching
    private let upstream: any ChunkStreaming

    public init(cache: any ChunkCaching, upstream: any ChunkStreaming) {
        self.cache = cache
        self.upstream = upstream
    }

    public func fetchDescriptor(songID: String) async throws -> StreamDescriptor {
        try await upstream.fetchDescriptor(songID: songID)
    }

    public func fetchChunk(songID: String, index: Int) async throws -> Data {
        let key = "\(songID):\(index)"
        if let cached = cache.data(forKey: key) {
            return cached
        }
        let data = try await upstream.fetchChunk(songID: songID, index: index)
        cache.store(data, forKey: key)
        return data
    }
}
