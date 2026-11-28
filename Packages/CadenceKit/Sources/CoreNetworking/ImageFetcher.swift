import CoreDomain
import Foundation

/// **Network 概念 / where "the network" actually lives in this app**: `session.data(from:)` is
/// the one and only place an HTTP request actually goes out for cover art — everything above it
/// (`RetryingImageFetcher` below, `CachingImageFetcher` in CoreDomain) is pure decoration around
/// this one call, never touching `URLSession` themselves. In this project the `URLSession` is
/// always configured with `SimulatedCDNURLProtocol` registered (see `SimulatedCDNRegistry`), so
/// nothing here ever hits a real server — but the *shape* of the code (validate the HTTP status
/// code, decode/transform the body, surface a typed `Error` on failure) is exactly what talking
/// to a real CDN/backend looks like; swapping in a production `URLSessionConfiguration` would
/// need zero changes to this class.
public final class RemoteImageFetcher: ImageFetching {
    private let session: URLSession
    private let maxPixelSize: Int

    public init(session: URLSession, maxPixelSize: Int = 240) {
        self.session = session
        self.maxPixelSize = maxPixelSize
    }

    public func fetchImageData(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        // Falling back to the full-res bytes on a decode failure is safer than losing the
        // cover entirely — downsampling is a memory optimization, not a correctness requirement.
        return ImageDownsampler.downsample(data: data, maxPixelSize: maxPixelSize) ?? data
    }

    // MARK: - 教学向对照：同一件事的三种并发写法 / Teaching aside: three styles, one operation
    //
    // `fetchImageData(from:)` above is the async/await version actually wired into
    // `AppComposer` (behind `RetryingImageFetcher`/`CachingImageFetcher`). `CombineImageFetcher`
    // (`CombineFetchers.swift`) does the *exact same* "fetch → validate status code → downsample"
    // work as a Combine `AnyPublisher` chain, wired into FeatureReels instead — so this project
    // already has the async/await-vs-Combine contrast live in production, just split across two
    // files/features rather than sitting side by side in one.
    //
    // 这个方法补的是第三种、也是历史更早的写法——`@escaping` completion handler。Swift
    // Concurrency（`async`）和 Combine（`Publisher`）出现之前，iOS 网络请求异步结果的标准表达
    // 方式就是这种"调用方传一个闭包，`URLSessionDataTask` 在后台线程跑完后回调它"。三种写法要
    // 解决的是同一个问题——"网络请求本质是异步的，怎么把结果交回调用方"——区别只在于"谁负责表达
    // '之后要做什么'": 这里是闭包参数，`CombineImageFetcher` 是 `Publisher`，`fetchImageData`
    // 是 `async` 函数的返回值。刻意保留在这里、从不被任何人调用——它的价值是可对照阅读的参照物，
    // 不是需要维护的功能代码；真正的生产路径三个来回都不会经过它。
    // `@escaping @Sendable` closure, not just `@escaping` — the closure crosses into
    // `URLSessionDataTask`'s own background delivery queue, same reasoning as the `@Sendable`
    // annotations on `ReelsViewModel`'s Combine closures (see that file's doc comment for the
    // full crash story): a plain `@escaping` closure would still compile, but Swift 6's strict
    // concurrency checker correctly flags it as capturable-from-two-threads-at-once.
    public func fetchImageDataWithEscaping(from url: URL, completion: @escaping @Sendable (Data?, Error?) -> Void) {
        session.dataTask(with: url) { [weak self] data, response, error in
            guard let self else {
                completion(nil, error)
                return
            }
            guard let data, let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                completion(nil, error ?? URLError(.badServerResponse))
                return
            }
            // Same downsampling step as `fetchImageData(from:)` — the "what" is identical here,
            // only "how the result gets back to the caller" differs.
            completion(ImageDownsampler.downsample(data: data, maxPixelSize: self.maxPixelSize) ?? data, nil)
        }.resume()
    }
}

/// Same shape as `RetryingChunkStreamer` (`ChunkStreamer.swift`) — retries the whole fetch with
/// exponential backoff, no shared mutable state to coordinate since each fetch is independent.
/// Cover art rides the exact same simulated weak-network profile as audio chunks, so it deserves
/// the same resiliency instead of silently going permanently blank on one bad roll.
public final class RetryingImageFetcher: ImageFetching {
    private let upstream: any ImageFetching
    private let maxAttempts: Int
    private let baseDelay: TimeInterval

    public init(upstream: any ImageFetching, maxAttempts: Int = 3, baseDelay: TimeInterval = 0.2) {
        precondition(maxAttempts >= 1)
        self.upstream = upstream
        self.maxAttempts = maxAttempts
        self.baseDelay = baseDelay
    }

    public func fetchImageData(from url: URL) async throws -> Data {
        var lastError: Error?
        for attempt in 0..<maxAttempts {
            do {
                return try await upstream.fetchImageData(from: url)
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
