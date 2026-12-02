import Foundation

public struct Song: Identifiable, Hashable, Sendable, Codable {
    public let id: String
    public let title: String
    public let artist: String
    public let coverURL: URL?
    public let streamURL: URL

    public init(id: String, title: String, artist: String, coverURL: URL?, streamURL: URL) {
        self.id = id
        self.title = title
        self.artist = artist
        self.coverURL = coverURL
        self.streamURL = streamURL
    }
}

/// Seam between FeatureLibrary and CoreNetworking — implemented by a real URLSession-backed
/// fetcher, faked in tests. "Get fresh data"; see `SongCatalogCaching` below for the
/// separate "remember the last good answer" seam.
///
/// Returns `CatalogItem`s, not bare `Song`s: the catalog response carries metadata, engagement
/// stats, and viewer state as three separate layers (see `Likes.swift`).
public protocol SongCatalogFetching: Sendable {
    func fetchCatalog() async throws -> [CatalogItem]
}

/// Persists the last successfully fetched catalog across launches — the disk-cache half of a
/// cache-first / stale-while-revalidate strategy. The Library screen should never render an
/// empty list on a cold start just because the network hasn't answered yet (or won't): a
/// well-known, long-solved problem for streaming apps, not something worth re-litigating per
/// launch. Composed alongside `SongCatalogFetching` rather than folded into it.
public protocol SongCatalogCaching: Sendable {
    func loadCachedCatalog() -> [Song]?
    func store(_ songs: [Song])
}
