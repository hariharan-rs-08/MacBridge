import AppKit
import CoreGraphics
import Foundation

/// S4: active user, lock and sleep signals.
enum SessionCommand {
    static func run(_ arguments: [String]) {
        // mblab session  log every session, lock and sleep signal with a timestamp.
        //
        // Sources compared (docs 4.17):
        //   [workspace]   NSWorkspace notifications (public): session active/resign,
        //                 will sleep/did wake, screens sleep/wake
        //   [distributed] com.apple.screenIsLocked / screenIsUnlocked (undocumented, Tier 3)
        //   [cgsession]   CGSessionCopyCurrentDictionary, polled every 250 ms (public
        //                 function; the "locked" key in it is undocumented)
        //
        // Try: lock (Ctrl-Cmd-Q) and unlock; let the display sleep; sleep the Mac;
        // switch to another macOS account (fast user switching) and back.


        let clock: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss.SSS"
            return f
        }()

        @Sendable func log(_ source: String, _ event: String) {
            print("\(clock.string(from: Date()))  [\(source)] \(event)")
        }

        struct SessionSnapshot: Equatable {
            var onConsole: Bool?
            var locked: Bool?
            var user: String?

            static func current() -> SessionSnapshot {
                guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return SessionSnapshot() }
                return SessionSnapshot(
                    onConsole: dict[kCGSessionOnConsoleKey as String] as? Bool,
                    locked: dict["CGSSessionScreenIsLocked"] as? Bool ?? false,   // key absent while unlocked
                    user: dict[kCGSessionUserNameKey as String] as? String
                )
            }

            var text: String {
                "onConsole=\(onConsole.map(String.init) ?? "?") locked=\(locked.map(String.init) ?? "?") user=\(user ?? "?")"
            }
        }

        let workspace = NSWorkspace.shared.notificationCenter
        let workspaceEvents: [(Notification.Name, String)] = [
            (NSWorkspace.sessionDidBecomeActiveNotification, "session became ACTIVE (this user is at the screen)"),
            (NSWorkspace.sessionDidResignActiveNotification, "session RESIGNED active (another user switched in)"),
            (NSWorkspace.willSleepNotification, "Mac WILL SLEEP"),
            (NSWorkspace.didWakeNotification, "Mac DID WAKE"),
            (NSWorkspace.screensDidSleepNotification, "screens did sleep"),
            (NSWorkspace.screensDidWakeNotification, "screens did wake"),
        ]
        for (name, text) in workspaceEvents {
            workspace.addObserver(forName: name, object: nil, queue: .main) { _ in
                log("workspace", "\(text)   | cgsession now: \(SessionSnapshot.current().text)")
            }
        }

        let distributed = DistributedNotificationCenter.default()
        for (name, text) in [("com.apple.screenIsLocked", "screen LOCKED"), ("com.apple.screenIsUnlocked", "screen UNLOCKED")] {
            distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                log("distributed", "\(text)   | cgsession now: \(SessionSnapshot.current().text)")
            }
        }

        nonisolated(unsafe) var last = SessionSnapshot.current()
        log("cgsession", "initial: \(last.text)")
        Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            let now = SessionSnapshot.current()
            if now != last {
                log("cgsession", "changed: \(now.text)")
                last = now
            }
        }

        print("Watching. Lock, unlock, sleep, or switch users; Ctrl-C to stop.")
        RunLoop.main.run()
    }
}
