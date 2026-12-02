import CoreDomain
import Foundation

/// `PUT` (like) / `DELETE` (unlike) on the song's like resource. The request names the target
/// state, so sending it again is harmless — see `LikeWriting`.
public final class RemoteLikeWriter: LikeWriting {
    private let session: URLSession

    public init(session: URLSession) {
        self.session = session
    }

    public func setLiked(_ isLiked: Bool, songID: String) async throws {
        var request = URLRequest(url: URL(string: "\(SimulatedCDNRegistry.scheme)://api/songs/\(songID)/like")!)
        request.httpMethod = isLiked ? "PUT" : "DELETE"
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}

/// Same decorator shape as the other `Retrying*` types, through the shared `withRetry`. Safe
/// only because the request is idempotent: if the server applied a like but the response was
/// lost, retrying `PUT` leaves the count where it is instead of adding a second like.
public final class RetryingLikeWriter: LikeWriting {
    private let upstream: any LikeWriting
    private let maxAttempts: Int
    private let baseDelay: TimeInterval

    public init(upstream: any LikeWriting, maxAttempts: Int = 3, baseDelay: TimeInterval = 0.2) {
        precondition(maxAttempts >= 1)
        self.upstream = upstream
        self.maxAttempts = maxAttempts
        self.baseDelay = baseDelay
    }

    public func setLiked(_ isLiked: Bool, songID: String) async throws {
        try await withRetry(maxAttempts: maxAttempts, baseDelay: baseDelay) {
            try await upstream.setLiked(isLiked, songID: songID)
        }
    }
}
