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

    public func registerCatalog(_ songs: [Song]) {
        lock.withLock { catalog = songs }
    }

    func fileURL(forSongID songID: String) -> URL? {
        lock.withLock { songFiles[songID] }
    }

    func coverFileURL(forSongID songID: String) -> URL? {
        lock.withLock { coverFiles[songID] }
    }

    func catalogSnapshot() -> [Song] {
        lock.withLock { catalog }
    }
}
