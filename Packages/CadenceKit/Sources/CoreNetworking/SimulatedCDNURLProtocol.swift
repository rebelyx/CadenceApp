import CoreDomain
import Foundation

/// Stands in for a real streaming backend: `cadence-cdn://<songID>/meta` returns a
/// `StreamDescriptor`, `cadence-cdn://<songID>/chunk/<index>` returns that chunk's raw PCM
/// bytes, sliced out of whichever local wav file `SimulatedCDNRegistry` has registered for
/// that songID. Registered on a `URLSessionConfiguration` so `RemoteChunkStreamer` talks to
/// it through completely ordinary `URLSession` calls.
final class SimulatedCDNURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.scheme == SimulatedCDNRegistry.scheme
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url, let host = url.host else {
            fail(.badURL)
            return
        }
        let pathComponents = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "catalog":
            respondWithCatalog()
        case "covers":
            respondWithCover(songID: pathComponents.first)
        case "api":
            respondWithAPI(pathComponents: pathComponents)
        default:
            respondWithStreamingEndpoint(songID: host, pathComponents: pathComponents)
        }
    }

    private func respondWithCatalog() {
        do {
            let data = try JSONEncoder().encode(SimulatedCDNRegistry.shared.catalogSnapshot())
            respond(data: data, mimeType: "application/json")
        } catch {
            fail(.cannotParseResponse)
        }
    }

    /// `PUT` / `DELETE cadence-cdn://api/songs/<songID>/like` — set the viewer's like on a song.
    /// 204 No Content on success. The state change happens only if the simulated network lets
    /// the request through: a failed request must leave the server untouched, or the client's
    /// rollback would disagree with the server.
    private func respondWithAPI(pathComponents: [String]) {
        guard pathComponents.count == 3, pathComponents[0] == "songs", pathComponents[2] == "like" else {
            respondNotFound()
            return
        }
        let songID = pathComponents[1]
        let isLiked: Bool
        switch request.httpMethod {
        case "PUT": isLiked = true
        case "DELETE": isLiked = false
        default:
            respondNotFound()
            return
        }
        respond(data: Data(), mimeType: "application/json", statusCode: 204) {
            SimulatedCDNRegistry.shared.setLiked(isLiked, songID: songID)
        }
    }

    private func respondWithCover(songID: String?) {
        guard let songID, let fileURL = SimulatedCDNRegistry.shared.coverFileURL(forSongID: songID) else {
            respondNotFound()
            return
        }
        guard let data = try? Data(contentsOf: fileURL) else {
            fail(.cannotParseResponse)
            return
        }
        respond(data: data, mimeType: "image/jpeg")
    }

    private func respondWithStreamingEndpoint(songID: String, pathComponents: [String]) {
        guard let fileURL = SimulatedCDNRegistry.shared.fileURL(forSongID: songID) else {
            respondNotFound()
            return
        }

        // `/full` — whole-file bytes in one response, for FeatureReels' Combine
        // `dataTaskPublisher` demo. Deliberately bypasses the `meta`/`chunk` slicing below:
        // that machinery exists to serve chunked/gapless streaming, which isn't the point here —
        // Reels wants one non-trivial-sized request-response.
        if pathComponents.first == "full" {
            guard let data = try? Data(contentsOf: fileURL) else {
                fail(.cannotParseResponse)
                return
            }
            // `SimulatedCDNRegistry.shared.conditions`' 400KB/s cap was calibrated for
            // ~1-second chunks and cover thumbnails, not a whole WAV file (up to ~29MB) — applying it
            // here would make "tap the tab and it auto-plays" take *minutes*, which isn't how
            // any real streaming app behaves either (they all progressively buffer, never
            // block on the full asset). Keep the same failure rate (so retry still has
            // something real to do) but drop the bandwidth throttle for this one endpoint.
            let conditions = SimulatedCDNRegistry.shared.conditions
            respond(
                data: data,
                mimeType: "audio/wav",
                conditions: WeakNetworkConditions(
                    artificialLatency: conditions.artificialLatency,
                    bytesPerSecond: nil,
                    failureRate: conditions.failureRate
                )
            )
            return
        }

        do {
            let format = try WAVFileSlicer.parseFormat(fileURL: fileURL)
            let descriptor = WAVFileSlicer.descriptor(for: format, chunkDuration: SimulatedCDNRegistry.shared.chunkDuration)

            switch pathComponents.first {
            case "meta":
                respond(data: try JSONEncoder().encode(descriptor), mimeType: "application/json")
            case "chunk":
                guard pathComponents.count >= 2, let index = Int(pathComponents[1]),
                      (0..<descriptor.chunkCount).contains(index) else {
                    respondNotFound()
                    return
                }
                let frameRange = descriptor.frameRange(forChunk: index)
                let data = try WAVFileSlicer.readChunk(fileURL: fileURL, format: format, frameRange: frameRange)
                respond(data: data, mimeType: "application/octet-stream")
            default:
                respondNotFound()
            }
        } catch {
            fail(.cannotParseResponse)
        }
    }

    override func stopLoading() {}

    /// - Parameter applyOnServer: the server-side effect of a write request, run only if the
    ///   simulated network delivers it; returning `false` answers 404.
    private func respond(
        data: Data,
        mimeType: String,
        conditions: WeakNetworkConditions? = nil,
        statusCode: Int = 200,
        applyOnServer: (@Sendable () -> Bool)? = nil
    ) {
        let conditions = conditions ?? SimulatedCDNRegistry.shared.conditions
        let delay = conditions.simulatedDelay(forByteCount: data.count)
        let shouldFail = conditions.shouldSimulateFailure()
        deliver(after: delay) { [weak self] in
            guard let self else { return }
            if shouldFail {
                self.fail(.networkConnectionLost)
                return
            }
            if let applyOnServer, !applyOnServer() {
                self.respondNotFound()
                return
            }
            guard let url = self.request.url,
                  let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mimeType]) else {
                self.fail(.cannotParseResponse)
                return
            }
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func respondNotFound() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil) else {
            fail(.cannotParseResponse)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func fail(_ code: URLError.Code) {
        client?.urlProtocol(self, didFailWithError: URLError(code))
    }

    /// An earlier version of this method used `Thread.sleep` here. With the prefetch window
    /// firing several concurrent chunk fetches, `xcrun simctl log show` showed their logged
    /// durations growing ~linearly (≈600ms, 1200ms, 1800ms) instead of all landing around the
    /// same ~600ms — something was serializing `startLoading()` calls across requests sharing
    /// this URLProtocol. `asyncAfter` lets `startLoading()` return immediately so whatever that
    /// shared resource is, this method no longer occupies it for the length of the delay.
    private func deliver(after delay: TimeInterval, _ work: @escaping @Sendable () -> Void) {
        guard delay > 0 else {
            work()
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work)
    }
}
