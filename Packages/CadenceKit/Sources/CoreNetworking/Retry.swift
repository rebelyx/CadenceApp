import Foundation

/// The one retry-with-exponential-backoff loop the three `Retrying*` decorators share.
///
/// **为什么抽成一个函数 / why one function, not three copies**: 三个装饰器
/// （`RetryingChunkStreamer`、`RetryingImageFetcher`、`RetryingSongCatalogFetcher`）原来各自复制了
/// 同一段 15 行的循环。复制的代价不只是行数：每个类都要自己决定"哪些方法要重试"，于是
/// `RetryingChunkStreamer` 漏掉了 `fetchDescriptor`，取歌曲格式信息失败一次就直接放弃，而模拟 CDN
/// 对这个请求同样有失败率，`PlayerViewModel` 又会吞掉这个错误，结果就是偶尔切歌没声音、也没有报错。
/// 算法只写一次，装饰器只负责"把哪些调用交给它"，漏掉的那种问题就一眼能看出来。
///
/// 三个协议的方法签名各不相同，没法写成一个通用的装饰器类；业界的常规做法就是这样一个接收闭包的函数。
///
/// - Parameters:
///   - maxAttempts: total tries including the first one; must be at least 1.
///   - baseDelay: wait after the first failure. Each later wait doubles: `baseDelay`, 2×, 4×…
///     (see the backoff explanation at the top of `ChunkStreamer.swift`).
/// - Throws: the last attempt's error, or `CancellationError` if the task is cancelled while
///   waiting between attempts.
func withRetry<T>(
    maxAttempts: Int,
    baseDelay: TimeInterval,
    _ operation: () async throws -> T
) async throws -> T {
    precondition(maxAttempts >= 1)
    var attempt = 0
    while true {
        do {
            return try await operation()
        } catch {
            attempt += 1
            guard attempt < maxAttempts else { throw error }
            let backoff = baseDelay * pow(2, Double(attempt - 1))
            try await Task.sleep(for: .seconds(backoff))
        }
    }
}
