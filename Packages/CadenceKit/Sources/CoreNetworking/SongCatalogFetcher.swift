import CoreDomain
import Foundation

public final class RemoteSongCatalogFetcher: SongCatalogFetching {
    private let session: URLSession

    public init(session: URLSession) {
        self.session = session
    }

    public func fetchCatalog() async throws -> [CatalogItem] {
        let url = URL(string: "\(SimulatedCDNRegistry.scheme)://catalog/list")!
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode([CatalogItem].self, from: data)
    }
}

/// Same shape as `RetryingChunkStreamer`/`RetryingImageFetcher` (`ChunkStreamer.swift`,
/// `ImageFetcher.swift`) — the catalog request rides the same simulated weak-network profile as
/// chunks and cover art, so a single bad roll shouldn't leave the whole Library permanently stuck
/// on "No Songs Yet" with no way to recover short of force-quitting the app.
public final class RetryingSongCatalogFetcher: SongCatalogFetching {
    private let upstream: any SongCatalogFetching
    private let maxAttempts: Int
    private let baseDelay: TimeInterval

    public init(upstream: any SongCatalogFetching, maxAttempts: Int = 3, baseDelay: TimeInterval = 0.2) {
        precondition(maxAttempts >= 1)
        self.upstream = upstream
        self.maxAttempts = maxAttempts
        self.baseDelay = baseDelay
    }

    public func fetchCatalog() async throws -> [CatalogItem] {
        try await withRetry(maxAttempts: maxAttempts, baseDelay: baseDelay) {
            try await upstream.fetchCatalog()
        }
    }
}
