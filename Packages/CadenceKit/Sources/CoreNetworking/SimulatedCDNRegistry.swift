import CoreDomain
import Foundation

/// Thread-safe registry the App composition root populates once at launch (songID -> bundled
/// wav file, plus the catalog JSON and cover art files) so `SimulatedCDNURLProtocol` has
/// something to serve. Also holds the injected weak-network profile and chunk duration, since
/// both the URLProtocol (building responses) and tests need to agree on them.
public final class SimulatedCDNRegistry: @unchecked Sendable {
    public static let shared = SimulatedCDNRegistry()
    public static let scheme = "cadence-cdn"

    private let lock = NSLock()
    private var songFiles: [String: URL] = [:]
    private var coverFiles: [String: URL] = [:]
    private var catalog: [Song] = []
    /// Server-side like state — the mock backend's "database". Assigned once per launch in
    /// `registerCatalog`, changed only by like/unlike requests, so every fetch within a launch
    /// sees the same numbers.
    private var likeCounts: [String: Int] = [:]
    private var likedSongIDs: Set<String> = []
    private var _conditions: WeakNetworkConditions = .none
    private var _chunkDuration: TimeInterval = 1.0

    private init() {}

    public static func makeSimulatedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SimulatedCDNURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    public var conditions: WeakNetworkConditions {
        get { lock.withLock { _conditions } }
        set { lock.withLock { _conditions = newValue } }
    }

    public var chunkDuration: TimeInterval {
        get { lock.withLock { _chunkDuration } }
        set { lock.withLock { _chunkDuration = newValue } }
    }

    public func register(songID: String, fileURL: URL) {
        lock.withLock { songFiles[songID] = fileURL }
    }

    public func registerCover(songID: String, fileURL: URL) {
        lock.withLock { coverFiles[songID] = fileURL }
    }

    /// Also seeds each song's like count with a random value in `likeCountRange` and clears
    /// the viewer's likes — once per launch, which is what makes every launch show new numbers
    /// while every request within one launch agrees.
    public func registerCatalog(_ songs: [Song], likeCountRange: ClosedRange<Int> = 10...1000) {
        lock.withLock {
            catalog = songs
            likeCounts = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, Int.random(in: likeCountRange)) })
            likedSongIDs = []
        }
    }

    func fileURL(forSongID songID: String) -> URL? {
        lock.withLock { songFiles[songID] }
    }

    func coverFileURL(forSongID songID: String) -> URL? {
        lock.withLock { coverFiles[songID] }
    }

    func catalogSnapshot() -> [CatalogItem] {
        lock.withLock {
            catalog.map { song in
                CatalogItem(
                    song: song,
                    stats: SongStats(likeCount: likeCounts[song.id, default: 0]),
                    viewer: SongViewerState(isLiked: likedSongIDs.contains(song.id))
                )
            }
        }
    }

    /// Server-side handling of `PUT`/`DELETE .../like`: sets the target state. Setting the
    /// state the song is already in changes nothing — idempotent, like a real backend's. Returns
    /// `false` for an unknown song.
    func setLiked(_ isLiked: Bool, songID: String) -> Bool {
        lock.withLock {
            guard likeCounts[songID] != nil else { return false }
            guard isLiked != likedSongIDs.contains(songID) else { return true }
            if isLiked {
                likedSongIDs.insert(songID)
                likeCounts[songID, default: 0] += 1
            } else {
                likedSongIDs.remove(songID)
                likeCounts[songID, default: 0] -= 1
            }
            return true
        }
    }

    /// The server's current state for one song, for tests.
    func likeState(songID: String) -> (likeCount: Int, isLiked: Bool)? {
        lock.withLock {
            likeCounts[songID].map { ($0, likedSongIDs.contains(songID)) }
        }
    }
}
