import AgentRuntime
import AppKit
import CoreGraphics
import Foundation

/// The real Mac's session state (docs 4.17, spike S4).
///
/// - Active user: `CGSessionCopyCurrentDictionary` `kCGSessionOnConsoleKey`
///   and the `NSWorkspace` session notifications (public, tier 1).
/// - Locked screen: the `com.apple.screenIsLocked` / `screenIsUnlocked`
///   distributed notifications and the `CGSSessionScreenIsLocked` key
///   (undocumented, tier 3, ADR-018). When neither says anything, the
///   screen counts as locked.
/// - Sleep: `NSWorkspace.willSleepNotification` / `didWakeNotification`.
public final class MacSessionEnvironment: SessionEnvironment, @unchecked Sendable {
    public let events: AsyncStream<EnvironmentEvent>
    private let continuation: AsyncStream<EnvironmentEvent>.Continuation
    private let lock = NSLock()
    /// From the distributed notifications; nil until one arrives.
    private var notifiedLocked: Bool?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    public init() {
        (events, continuation) = AsyncStream.makeStream(of: EnvironmentEvent.self, bufferingPolicy: .bufferingNewest(16))
        let workspace = NSWorkspace.shared.notificationCenter
        let mapping: [(NSNotification.Name, EnvironmentEvent)] = [
            (NSWorkspace.willSleepNotification, .willSleep),
            (NSWorkspace.didWakeNotification, .didWake),
            (NSWorkspace.sessionDidResignActiveNotification, .userSwitchedOut),
            (NSWorkspace.sessionDidBecomeActiveNotification, .userSwitchedIn),
        ]
        for (name, event) in mapping {
            let token = workspace.addObserver(forName: name, object: nil, queue: nil) { [continuation] _ in
                continuation.yield(event)
            }
            observers.append((workspace, token))
        }
        let distributed = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            let token = distributed.addObserver(forName: NSNotification.Name(name), object: nil, queue: nil) { [weak self, continuation] _ in
                self?.lock.withLock { self?.notifiedLocked = locked }
                continuation.yield(locked ? .screenLocked : .screenUnlocked)
            }
            observers.append((distributed, token))
        }
    }

    deinit {
        for (center, token) in observers { center.removeObserver(token) }
        continuation.finish()
    }

    public var isActiveConsoleUser: Bool {
        guard let session = Self.sessionDictionary() else { return true }   // can't tell: don't stop serving
        return (session[kCGSessionOnConsoleKey as String] as? Bool) ?? true
    }

    public var isScreenLocked: Bool {
        if let notified = lock.withLock({ notifiedLocked }) { return notified }
        guard let session = Self.sessionDictionary() else { return true }    // unknown: assume locked (4.17)
        return Self.lockedFlag(in: session)
    }

    /// The CGSession key is present (and true) only while locked on current macOS.
    static func lockedFlag(in session: [String: Any]) -> Bool {
        (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    private static func sessionDictionary() -> [String: Any]? {
        CGSessionCopyCurrentDictionary() as? [String: Any]
    }
}
