import CoreDomain
import Foundation

public final class RemoteSongCatalogFetcher: SongCatalogFetching {
    private let session: URLSession

    public init(session: URLSession) {
        self.session = session
    }

    public func fetchSongs() async throws -> [Song] {
        let url = URL(string: "\(SimulatedCDNRegistry.scheme)://catalog/list")!
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode([Song].self, from: data)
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

    public func fetchSongs() async throws -> [Song] {
        var lastError: Error?
        for attempt in 0..<maxAttempts {
            do {
                return try await upstream.fetchSongs()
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
