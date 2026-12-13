import Foundation

/// Why a control couldn't run, mapped to wire errors by the handler.
public enum ControlError: Error, Sendable, Equatable {
    case osPermissionRequired(String)   // Accessibility, Automation
    case unsupported(String)
    case notFound(String)
    case failed(String)
}

public enum MediaKey: String, Sendable, CaseIterable {
    case playPause, next, previous
}

public struct AudioOutput: Sendable, Equatable {
    public var id: String               // the device UID
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// The current output and what it supports (S7 finding 1: many outputs
/// have only per-channel volume, some none at all).
public struct AudioState: Sendable, Equatable {
    public var volume: Double?          // 0–100; nil: no software volume
    public var muted: Bool?             // nil: no software mute
    public var outputID: String?
    public var outputs: [AudioOutput]
    public init(volume: Double?, muted: Bool?, outputID: String?, outputs: [AudioOutput]) {
        self.volume = volume
        self.muted = muted
        self.outputID = outputID
        self.outputs = outputs
    }
}

public struct RunningApp: Sendable, Equatable {
    public var bundleID: String
    public var name: String
    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// What the agent can do to the Mac: the narrow adapters of docs 4.7 step 9.
/// `MacSystemControls` is the real one; tests use `FakeSystemControls`.
public protocol SystemControls: Sendable {
    func audioState() -> AudioState
    func setVolume(_ percent: Double) throws(ControlError)
    func setMute(_ muted: Bool) throws(ControlError)
    func setOutput(_ id: String) throws(ControlError)

    var accessibilityTrusted: Bool { get }
    func press(_ key: MediaKey) throws(ControlError)

    func appName(bundleID: String) -> String?
    func launch(bundleID: String) async throws(ControlError)
    /// Regular (Dock) apps only.
    func runningApps() -> [RunningApp]
    func quit(bundleID: String, force: Bool) throws(ControlError)

    func isInstalled(bundleID: String) -> Bool
    func mediaAppCommand(bundleID: String, command: MediaKey) async throws(ControlError)

    func shortcutNames() async -> [String]
    func runShortcut(_ name: String) async throws(ControlError)

    /// Fires when audio devices, volume or running apps change.
    var changes: AsyncStream<Void> { get }
}

/// For tests and previews: records what was asked.
public final class FakeSystemControls: SystemControls, @unchecked Sendable {
    private let lock = NSLock()
    private var state: AudioState
    private var apps: [RunningApp]
    private var installed: Set<String>
    private var log: [String] = []
    public var accessibilityTrusted: Bool
    public var shortcuts: [String]
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    public init(audio: AudioState = AudioState(volume: 50, muted: false, outputID: "speakers",
                                               outputs: [AudioOutput(id: "speakers", name: "Speakers"), AudioOutput(id: "buds", name: "Headphones")]),
                running: [RunningApp] = [RunningApp(bundleID: "com.apple.Safari", name: "Safari")],
                installed: Set<String> = ["com.apple.Safari", "com.apple.Music", "com.apple.Notes"],
                accessibilityTrusted: Bool = true, shortcuts: [String] = ["Start focus", "Dim lights"]) {
        state = audio
        apps = running
        self.installed = installed
        self.accessibilityTrusted = accessibilityTrusted
        self.shortcuts = shortcuts
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    public var calls: [String] { lock.withLock { log } }
    private func record(_ call: String) { lock.withLock { log.append(call) } }

    public func audioState() -> AudioState { lock.withLock { state } }

    public func setVolume(_ percent: Double) throws(ControlError) {
        guard lock.withLock({ state.volume }) != nil else { throw .unsupported("no software volume") }
        lock.withLock { state.volume = percent }
        record("volume \(Int(percent))")
        continuation.yield()
    }

    public func setMute(_ muted: Bool) throws(ControlError) {
        lock.withLock { state.muted = muted }
        record("mute \(muted)")
        continuation.yield()
    }

    public func setOutput(_ id: String) throws(ControlError) {
        guard lock.withLock({ state.outputs.contains { $0.id == id } }) else { throw .notFound(id) }
        lock.withLock { state.outputID = id }
        record("output \(id)")
        continuation.yield()
    }

    public func press(_ key: MediaKey) throws(ControlError) {
        guard accessibilityTrusted else { throw .osPermissionRequired("Accessibility") }
        record("key \(key.rawValue)")
    }

    public func appName(bundleID: String) -> String? {
        installed.contains(bundleID) ? bundleID.split(separator: ".").last.map(String.init) : nil
    }

    public func launch(bundleID: String) async throws(ControlError) {
        guard installed.contains(bundleID) else { throw .notFound(bundleID) }
        lock.withLock {
            if !apps.contains(where: { $0.bundleID == bundleID }) { apps.append(RunningApp(bundleID: bundleID, name: appName(bundleID: bundleID) ?? bundleID)) }
        }
        record("launch \(bundleID)")
        continuation.yield()
    }

    public func runningApps() -> [RunningApp] { lock.withLock { apps } }

    public func quit(bundleID: String, force: Bool) throws(ControlError) {
        guard lock.withLock({ apps.contains { $0.bundleID == bundleID } }) else { throw .notFound(bundleID) }
        lock.withLock { apps.removeAll { $0.bundleID == bundleID } }
        record("quit \(bundleID) force=\(force)")
        continuation.yield()
    }

    public func isInstalled(bundleID: String) -> Bool { installed.contains(bundleID) }

    public func mediaAppCommand(bundleID: String, command: MediaKey) async throws(ControlError) {
        guard installed.contains(bundleID) else { throw .unsupported(bundleID) }
        record("app \(bundleID) \(command.rawValue)")
    }

    public func shortcutNames() async -> [String] { shortcuts }

    public func runShortcut(_ name: String) async throws(ControlError) {
        guard shortcuts.contains(name) else { throw .notFound(name) }
        record("shortcut \(name)")
    }
}
