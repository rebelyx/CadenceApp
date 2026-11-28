import Foundation

/// Seam between FeatureLibrary and CoreNetworking — implemented by a real URLSession-backed
/// fetcher (which also downsamples before returning), faked in tests.
public protocol ImageFetching: Sendable {
    func fetchImageData(from url: URL) async throws -> Data
}

/// Cache-then-network decorator for cover art. Lives here (not in the App target) because it
/// only touches the `ImageFetching`/`ChunkCaching` protocols above — no AVFoundation, no
/// URLSession — so it's testable with two fakes and keeps CoreCache/CoreNetworking as siblings
/// that never depend on each other (see the architecture ADR). Same shape as
/// `CachingChunkStreamer` (`ChunkStreaming.swift`) for the same reason.
public final class CachingImageFetcher: ImageFetching {
    private let cache: any ChunkCaching
    private let upstream: any ImageFetching

    public init(cache: any ChunkCaching, upstream: any ImageFetching) {
        self.cache = cache
        self.upstream = upstream
    }

    public func fetchImageData(from url: URL) async throws -> Data {
        let key = url.absoluteString
        if let cached = cache.data(forKey: key) {
            return cached
        }
        let data = try await upstream.fetchImageData(from: url)
        cache.store(data, forKey: key)
        return data
    }
}
