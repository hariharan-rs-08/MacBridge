import BridgeCore
import Foundation

/// A clock that only moves when a test says so. `sleep(for:)` suspends until
/// `advance(by:)` moves time past the wake-up point, so timer code can be
/// tested without waiting. (Cancellation of a sleeping task is not modelled.)
public final class ManualClock: BridgeClock, @unchecked Sendable {
    private struct Sleeper {
        let wakeAt: TimeInterval
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var current: TimeInterval
    private var sleepers: [Sleeper] = []

    public init(now: TimeInterval = 0) {
        current = now
    }

    public var now: TimeInterval { lock.withLock { current } }

    /// Number of tasks currently sleeping on this clock.
    public var sleeperCount: Int { lock.withLock { sleepers.count } }

    public func advance(by seconds: TimeInterval) {
        let due: [Sleeper] = lock.withLock {
            current += seconds
            let ready = sleepers.filter { $0.wakeAt <= current }
            sleepers.removeAll { $0.wakeAt <= current }
            return ready
        }
        for sleeper in due.sorted(by: { $0.wakeAt < $1.wakeAt }) {
            sleeper.continuation.resume()
        }
    }

    public func sleep(for seconds: TimeInterval) async throws {
        guard seconds > 0 else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumeNow: Bool = lock.withLock {
                let wakeAt = current + seconds
                if wakeAt <= current { return true }
                sleepers.append(Sleeper(wakeAt: wakeAt, continuation: continuation))
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}
