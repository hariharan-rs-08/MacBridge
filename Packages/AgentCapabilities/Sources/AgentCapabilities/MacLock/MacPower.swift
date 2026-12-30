import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOKit.pwr_mgt

/// Locking, waking and keeping the Mac awake, and what the Mac card shows
/// about it (Mac Lock, 2026-12-29).
///
/// - Lock: `SACLockScreenImmediate` from login.framework, the call behind
///   the Apple menu's Lock Screen (undocumented, tier 3, ADR-018); when it's
///   missing or fails, `pmset displaysleepnow`, which locks when the Mac asks
///   for its password immediately.
/// - Wake: `IOPMAssertionDeclareUserActivity` turns the display on (public).
/// - Keep awake: a `PreventUserIdleSystemSleep` assertion (public), like
///   `caffeinate -i`; the display may still sleep.
/// - Locked: the `com.apple.screenIsLocked` / `screenIsUnlocked` distributed
///   notifications and the session's `CGSSessionScreenIsLocked` key.
public final class MacPower: @unchecked Sendable {
    public var onChange: (@Sendable () -> Void)? {
        get { lock.withLock { changeHandler } }
        set { lock.withLock { changeHandler = newValue } }
    }

    private let lock = NSLock()
    private var changeHandler: (@Sendable () -> Void)?
    private var notifiedLocked: Bool?
    private var lockedSince: Date?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var keepAwakeID: IOPMAssertionID?
    private var keepAwakeUntil: Date?
    private var keepAwakeTimer: Task<Void, Never>?
    private var wakeID: IOPMAssertionID?

    public init() {
        let distributed = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            let token = distributed.addObserver(forName: NSNotification.Name(name), object: nil, queue: nil) { [weak self] _ in
                self?.lockChanged(locked)
            }
            observers.append((distributed, token))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.changed() }
            observers.append((workspace, token))
        }
    }

    deinit {
        for (center, token) in observers { center.removeObserver(token) }
        keepAwakeTimer?.cancel()
        if let keepAwakeID { IOPMAssertionRelease(keepAwakeID) }
        if let wakeID { IOPMAssertionRelease(wakeID) }
    }

    private func lockChanged(_ locked: Bool) {
        lock.withLock {
            notifiedLocked = locked
            lockedSince = locked ? Date() : nil
        }
        Log.macLock.info("Screen \(locked ? "locked" : "unlocked", privacy: .public)")
        changed()
    }

    private func changed() { onChange?() }

    // MARK: - Reading

    public struct Status: Sendable, Equatable {
        public var locked: Bool
        public var lockedSince: Date?
        public var displayOn: Bool
        public var keepers: [SleepKeeper]
        public var keptAwake: Bool
        /// Nil while kept awake: until turned off.
        public var keptAwakeUntil: Date?
    }

    public func status() -> Status {
        let (notified, since, kept, until) = lock.withLock { (notifiedLocked, lockedSince, keepAwakeID != nil, keepAwakeUntil) }
        let locked = notified ?? Self.sessionLocked()
        return Status(locked: locked, lockedSince: locked ? since : nil, displayOn: CGDisplayIsAsleep(CGMainDisplayID()) == 0,
                      keepers: Self.sleepKeepers(excluding: getpid()), keptAwake: kept, keptAwakeUntil: kept ? until : nil)
    }

    static func sessionLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    /// Processes holding sleep assertions, by name (one entry per process),
    /// without macOS's own "while the display is on" and user-activity ones.
    static func sleepKeepers(excluding own: Int32) -> [SleepKeeper] {
        var unmanaged: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&unmanaged) == kIOReturnSuccess,
              let byProcess = unmanaged?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        var keepers: [String: SleepKeeper] = [:]
        for (pidNumber, assertions) in byProcess {
            let pid = pidNumber.int32Value
            guard pid != own else { continue }
            let types = Set(assertions.compactMap { $0[kIOPMAssertionTypeKey] as? String })
            guard let kind = SleepKeeper.Kind(types: types) else { continue }
            let process = ServerScanner.processName(pid) ?? ""
            guard let name = SleepKeeper.displayName(process: process, appName: NSRunningApplication(processIdentifier: pid)?.localizedName) else {
                continue
            }
            let merged = keepers[name].map { $0.kind == .display || kind == .display ? SleepKeeper.Kind.display : .system } ?? kind
            keepers[name] = SleepKeeper(name: name, kind: merged)
        }
        return keepers.values.sorted { $0.name.localizedLowercase < $1.name.localizedLowercase }
    }

    // MARK: - Actions

    public enum Failure: Error, Sendable, Equatable { case lockFailed, wakeFailed, keepAwakeFailed }

    /// Locks now; true when the lock call ran, false when it fell back to display sleep.
    @discardableResult
    public func lockScreen() async throws(Failure) -> Bool {
        if Self.lockImmediately() {
            Log.macLock.info("Locked with the lock call")
            return true
        }
        do throws(ToolRunner.Failure) {
            _ = try await ToolRunner.run("/usr/bin/pmset", ["displaysleepnow"], timeout: 5)
            Log.macLock.notice("Lock call unavailable: slept the display instead")
            return false
        } catch {
            Log.macLock.error("Couldn't lock: \(String(describing: error), privacy: .public)")
            throw .lockFailed
        }
    }

    /// `SACLockScreenImmediate()`, if this macOS has it; true when it returned 0.
    static func lockImmediately() -> Bool {
        typealias LockCall = @convention(c) () -> Int32
        guard let framework = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/A/login", RTLD_LAZY) else { return false }
        guard let symbol = dlsym(framework, "SACLockScreenImmediate") else { return false }
        return unsafeBitCast(symbol, to: LockCall.self)() == 0
    }

    /// Turns the display on, as if someone touched the Mac.
    public func wake() throws(Failure) {
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionDeclareUserActivity("MacBridge: woken from a paired device" as CFString, kIOPMUserActiveLocal, &id)
        guard result == kIOReturnSuccess else { throw .wakeFailed }
        let previous = lock.withLock { () -> IOPMAssertionID? in
            defer { wakeID = id }
            return wakeID
        }
        if let previous { IOPMAssertionRelease(previous) }
        Log.macLock.info("Woke the display")
    }

    /// On for `minutes` (nil: until turned off), or off.
    public func keepAwake(_ on: Bool, minutes: Int?) throws(Failure) {
        releaseKeepAwake()
        guard on else {
            Log.macLock.info("Keep awake off")
            changed()
            return
        }
        var id = IOPMAssertionID(0)
        let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 "MacBridge: kept awake from a paired device" as CFString, &id)
        guard result == kIOReturnSuccess else { throw .keepAwakeFailed }
        let until = minutes.map { Date().addingTimeInterval(TimeInterval($0 * 60)) }
        let timer = minutes.map { minutes in
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled else { return }
                Log.macLock.info("Keep awake ended after \(minutes, privacy: .public) min")
                self?.releaseKeepAwake()
                self?.changed()
            }
        }
        lock.withLock {
            keepAwakeID = id
            keepAwakeUntil = until
            keepAwakeTimer = timer
        }
        Log.macLock.info("Keep awake on \(minutes.map { "for \($0) min" } ?? "until turned off", privacy: .public)")
        changed()
    }

    private func releaseKeepAwake() {
        let (id, timer) = lock.withLock { () -> (IOPMAssertionID?, Task<Void, Never>?) in
            defer {
                keepAwakeID = nil
                keepAwakeUntil = nil
                keepAwakeTimer = nil
            }
            return (keepAwakeID, keepAwakeTimer)
        }
        timer?.cancel()
        if let id { IOPMAssertionRelease(id) }
    }
}

/// A process keeping the Mac (or its display) awake.
public struct SleepKeeper: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case system, display

        /// Nil for assertions that don't keep the Mac awake on their own.
        init?(types: Set<String>) {
            if !types.isDisjoint(with: ["PreventUserIdleDisplaySleep", "NoDisplaySleepAssertion"]) {
                self = .display
            } else if !types.isDisjoint(with: ["PreventUserIdleSystemSleep", "PreventSystemSleep", "NoIdleSleepAssertion"]) {
                self = .system
            } else {
                return nil
            }
        }
    }

    public var name: String
    public var kind: Kind

    /// What people know the process as; nil for macOS's own housekeeping
    /// (powerd's "while the display is on", WindowServer's activity).
    static func displayName(process: String, appName: String?) -> String? {
        switch process {
        case "powerd", "WindowServer", "loginwindow", "": return nil
        case "coreaudiod": return String(localized: "Sound playing")
        case "backupd": return String(localized: "Time Machine")
        case "softwareupdated": return String(localized: "Software Update")
        case "sharingd": return String(localized: "AirDrop and sharing")
        default: return appName ?? process
        }
    }

    public var detail: String {
        kind == .display ? String(localized: "Keeps the display on") : String(localized: "Keeps the Mac awake")
    }
}
