import Foundation

/// Reconnect timing (docs 4.6): 0.5 s doubling to 30 s with full jitter;
/// give up after 2 minutes without success; then a slow probe every 60 s.
public struct BackoffPolicy: Sendable, Equatable {
    public var base: TimeInterval
    public var multiplier: Double
    public var cap: TimeInterval
    public var failureWindow: TimeInterval
    public var slowProbeInterval: TimeInterval

    public init(base: TimeInterval = 0.5, multiplier: Double = 2, cap: TimeInterval = 30,
                failureWindow: TimeInterval = 120, slowProbeInterval: TimeInterval = 60) {
        self.base = base
        self.multiplier = multiplier
        self.cap = cap
        self.failureWindow = failureWindow
        self.slowProbeInterval = slowProbeInterval
    }

    public static let standard = BackoffPolicy()

    /// The largest delay for a retry attempt (0 = first retry).
    public func ceiling(attempt: Int) -> TimeInterval {
        min(cap, base * pow(multiplier, Double(min(max(attempt, 0), 64))))
    }

    /// Full jitter: uniformly random between 0 and the ceiling, so many
    /// companions reconnecting at once don't arrive together.
    public func delay<R: RandomNumberGenerator>(attempt: Int, random: inout R) -> TimeInterval {
        TimeInterval.random(in: 0...ceiling(attempt: attempt), using: &random)
    }
}
