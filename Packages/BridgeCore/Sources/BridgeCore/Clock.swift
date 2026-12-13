import Foundation

/// Monotonic time for timeouts, backoff and failure windows (docs 4.4).
/// Named `BridgeClock` to avoid clashing with Swift's `Clock` protocol.
/// Pure logic in this package takes `now` as a parameter instead; the clock
/// is what the app uses to supply it. Tests use `ManualClock` from
/// BridgeTestSupport.
public protocol BridgeClock: Sendable {
    /// Seconds on a monotonic timeline (not wall-clock time).
    var now: TimeInterval { get }
    func sleep(for seconds: TimeInterval) async throws
}

/// The real clock: time since boot, unaffected by changes to the date and time.
public struct SystemClock: BridgeClock {
    public init() {}

    public var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public func sleep(for seconds: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}
