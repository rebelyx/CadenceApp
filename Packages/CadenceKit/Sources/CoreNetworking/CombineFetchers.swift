import Combine
import CoreDomain
import Foundation

// MARK: - 为什么这里出现了 Combine / Why Combine shows up in this module here
//
// See `CombineNetworking.swift` in CoreDomain for the full rationale — these three classes are
// the concrete implementations of the protocols declared there, grouped together in one file
// for the same reason those three protocols are: all demonstrating the classic
// `dataTaskPublisher → operator chain → MVVM` pattern, always read/changed together.

/// The classic `dataTaskPublisher → tryMap(validate) → decode → retry` chain — the exact shape
/// everyone means when they say "MVVM networking with Combine". `RemoteSongCatalogFetcher`
/// (async/await) hits the same `catalog/list` endpoint; this is the same request, told twice.
public final class CombineSongCatalogFetcher: CombineSongCatalogFetching {
    private let session: URLSession

    public init(session: URLSession) {
        self.session = session
    }

    public func catalogPublisher() -> AnyPublisher<[CatalogItem], Error> {
        let url = URL(string: "\(SimulatedCDNRegistry.scheme)://catalog/list")!
        return session.dataTaskPublisher(for: url)
            .tryMap { data, response in
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                return data
            }
            .decode(type: [CatalogItem].self, decoder: JSONDecoder())
            // `.retry(2)` — Combine's built-in operator, and a real gotcha worth knowing: unlike
            // `RetryingSongCatalogFetcher`'s hand-rolled exponential backoff (Task.sleep between
            // attempts), `.retry(_:)` re-subscribes *immediately*, with no delay whatsoever.
            // Bolting on backoff the Combine way means dropping to something like
            // `.catch { error in Just(()).delay(for: ..., scheduler: ...).flatMap { self.catalogPublisher() } }`
            // wrapped in your own attempt-counting — noticeably more ceremony than a `for` loop
            // with `Task.sleep`, which is exactly the kind of thing that pushed the industry
            // toward async/await for anything retry-shaped. Left as plain `.retry(2)` here
            // (immediate, no backoff) since demonstrating *that* tradeoff honestly is more
            // valuable than quietly papering over it with a bespoke recursive operator chain.
            .retry(2)
            .eraseToAnyPublisher()
    }
}

/// Combine counterpart to `RemoteImageFetcher` — same ImageIO downsampling technique, folded
/// into the chain as a `.map` step instead of inline code in an `async` function body.
public final class CombineImageFetcher: CombineImageFetching {
    private let session: URLSession
    private let maxPixelSize: Int

    public init(session: URLSession, maxPixelSize: Int = 720) {
        self.session = session
        self.maxPixelSize = maxPixelSize
    }

    public func imagePublisher(for url: URL) -> AnyPublisher<Data, Error> {
        session.dataTaskPublisher(for: url)
            .tryMap { data, response in
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                return data
            }
            .map { [maxPixelSize] data in
                ImageDownsampler.downsample(data: data, maxPixelSize: maxPixelSize) ?? data
            }
            .retry(2)
            .eraseToAnyPublisher()
    }
}

/// Combine counterpart to `RemoteChunkStreamer`, but whole-file instead of chunked — hits the
/// `/full` endpoint (see `SimulatedCDNURLProtocol`). FeatureReels wants a payload that's
/// actually non-trivial in size (a whole song, not a thumbnail) to make "practicing a real
/// `dataTaskPublisher` request-response" mean something; chunking would only obscure that.
public final class CombineAudioFetcher: CombineAudioFetching {
    private let session: URLSession

    public init(session: URLSession) {
        self.session = session
    }

    public func audioDataPublisher(songID: String) -> AnyPublisher<Data, Error> {
        let url = URL(string: "\(SimulatedCDNRegistry.scheme)://\(songID)/full")!
        return session.dataTaskPublisher(for: url)
            .tryMap { data, response in
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                return data
            }
            .retry(2)
            .eraseToAnyPublisher()
    }
}
