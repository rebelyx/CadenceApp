import Foundation

/// `URLSessionConfiguration` has no built-in bandwidth-cap knob — real weak-network
/// simulation (Network Link Conditioner, Charles) works by intercepting at a different
/// layer. Since `SimulatedCDNURLProtocol` already stands in for the whole backend, the
/// throttling lives here instead.
public struct WeakNetworkConditions: Sendable {
    public var artificialLatency: TimeInterval
    public var bytesPerSecond: Int?
    public var failureRate: Double

    public init(artificialLatency: TimeInterval = 0, bytesPerSecond: Int? = nil, failureRate: Double = 0) {
        self.artificialLatency = artificialLatency
        self.bytesPerSecond = bytesPerSecond
        self.failureRate = min(max(failureRate, 0), 1)
    }

    public static let none = WeakNetworkConditions()

    func simulatedDelay(forByteCount count: Int) -> TimeInterval {
        var delay = artificialLatency
        if let bytesPerSecond, bytesPerSecond > 0 {
            delay += Double(count) / Double(bytesPerSecond)
        }
        return delay
    }

    func shouldSimulateFailure() -> Bool {
        failureRate > 0 && Double.random(in: 0..<1) < failureRate
    }
}
