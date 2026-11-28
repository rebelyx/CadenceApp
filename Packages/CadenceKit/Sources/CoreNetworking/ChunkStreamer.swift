import CoreDomain
import Foundation

/// **Network 概念 / retry-with-backoff, the standard resiliency pattern**: 弱网/丢包场景下，
/// "失败了就立刻重试"往往只是在同一个已经拥堵的网络条件下再打一次，大概率还是失败——业界通行的
/// 做法是"指数退避"（exponential backoff）：每次重试间隔翻倍（见下面 `RetryingChunkStreamer` 的
/// `baseDelay * pow(2, Double(attempt))`：第 0 次失败等 `baseDelay`，第 1 次等 2×`baseDelay`，
/// 第 2 次等 4×`baseDelay`……），给网络状况留出恢复的时间，而不是用请求"锤"一个本来就有问题的
/// 链路。这三个 `Retrying*` 装饰器（这里、`ImageFetcher.swift`、`SongCatalogFetcher.swift`）都
/// 是同一套模式：包一层 upstream，自己不知道 upstream 到底是不是网络请求，只知道"失败了，等一等，
/// 再试一次，试够 `maxAttempts` 次还不行就把最后一次的错误抛出去"。
public final class RemoteChunkStreamer: ChunkStreaming {
    private let session: URLSession

    /// Pass a configuration with `SimulatedCDNURLProtocol` registered (see
    /// `SimulatedCDNRegistry.makeSimulatedSession()`) — production code would instead point
    /// at a real CDN and skip the custom protocol entirely.
    public init(session: URLSession) {
        self.session = session
    }

    public func fetchDescriptor(songID: String) async throws -> StreamDescriptor {
        let (data, _) = try await session.data(from: metaURL(songID: songID))
        return try JSONDecoder().decode(StreamDescriptor.self, from: data)
    }

    public func fetchChunk(songID: String, index: Int) async throws -> Data {
        let (data, response) = try await session.data(from: chunkURL(songID: songID, index: index))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private func metaURL(songID: String) -> URL {
        URL(string: "\(SimulatedCDNRegistry.scheme)://\(songID)/meta")!
    }

    private func chunkURL(songID: String, index: Int) -> URL {
        URL(string: "\(SimulatedCDNRegistry.scheme)://\(songID)/chunk/\(index)")!
    }
}

/// Retries only the specific chunk that failed, with exponential backoff — deliberately not
/// a full thread-safe network manager (per the track brief): each fetch is independent, so
/// there's no shared mutable state to coordinate.
public final class RetryingChunkStreamer: ChunkStreaming {
    private let upstream: any ChunkStreaming
    private let maxAttempts: Int
    private let baseDelay: TimeInterval

    public init(upstream: any ChunkStreaming, maxAttempts: Int = 3, baseDelay: TimeInterval = 0.2) {
        precondition(maxAttempts >= 1)
        self.upstream = upstream
        self.maxAttempts = maxAttempts
        self.baseDelay = baseDelay
    }

    public func fetchDescriptor(songID: String) async throws -> StreamDescriptor {
        try await upstream.fetchDescriptor(songID: songID)
    }

    public func fetchChunk(songID: String, index: Int) async throws -> Data {
        var lastError: Error?
        for attempt in 0..<maxAttempts {
            do {
                return try await upstream.fetchChunk(songID: songID, index: index)
            } catch {
                lastError = error
                let isLastAttempt = attempt == maxAttempts - 1
                guard !isLastAttempt else { break }
                let backoff = baseDelay * pow(2, Double(attempt))
                try await Task.sleep(for: .seconds(backoff))
            }
        }
        throw lastError ?? URLError(.unknown)
    }
}
