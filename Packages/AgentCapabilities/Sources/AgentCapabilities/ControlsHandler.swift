import AgentRuntime
import BridgeCore
import BridgeProtocol
import Foundation

/// The control deck (FR-06, FR-07): actions with their policies, and
/// `state.subscribe` for the state widgets bind to. Each topic needs the
/// grant that its controls need, so a device only sees what it may use.
public actor ControlsHandler: StreamingOperationHandler {
    public static let mediaApps = ["com.apple.Music": "Music", "com.spotify.client": "Spotify"]

    private let controls: any SystemControls
    private let settings: @Sendable () async -> ControlSettings
    private let selfBundleID: String?
    private let clock: any BridgeClock
    private var subscribers: [UUID: (topics: Set<String>, continuation: AsyncStream<any BridgeBody>.Continuation)] = [:]
    private var watcher: Task<Void, Never>?

    public init(controls: any SystemControls, settings: @escaping @Sendable () async -> ControlSettings,
                selfBundleID: String? = Bundle.main.bundleIdentifier, clock: any BridgeClock = SystemClock()) {
        self.controls = controls
        self.settings = settings
        self.selfBundleID = selfBundleID
        self.clock = clock
    }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.stateSubscribe, kind: .read, permission: nil),
            OperationPolicy(.appsLaunch, kind: .command, permission: .applicationsLaunch, allowedWhileLocked: false,
                            rateLimit: RateLimit(5, per: 60)),
            OperationPolicy(.processesQuit, kind: .command, permission: .processesSignal, allowedWhileLocked: false,
                            requiresConfirmation: true, rateLimit: RateLimit(1, per: 5)),
            OperationPolicy(.audioSetVolume, kind: .command, permission: .mediaControl),
            OperationPolicy(.audioSetMute, kind: .command, permission: .mediaControl),
            OperationPolicy(.audioSetOutput, kind: .command, permission: .mediaControl),
            OperationPolicy(.mediaKey, kind: .command, permission: .mediaControl),
            OperationPolicy(.mediaAppCommand, kind: .command, permission: .mediaControl),
            OperationPolicy(.shortcutsRun, kind: .command, permission: .shortcutsExecute, allowedWhileLocked: false),
        ]
    }

    public func availability(of op: OperationID) async -> Availability {
        switch op {
        case .mediaKey: controls.accessibilityTrusted ? .available : .osPermissionRequired
        case .audioSetVolume: controls.audioState().volume == nil ? .unsupported : .available
        case .audioSetMute: controls.audioState().muted == nil ? .unsupported : .available
        case .mediaAppCommand: Self.mediaApps.keys.contains(where: controls.isInstalled) ? .available : .unsupported
        default: .available
        }
    }

    // MARK: - Commands

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        guard let op = request.header.op else { throw WireError(code: .invalidInput, message: "Missing operation.") }
        do throws(ControlError) {
            try await run(op, request)
        } catch {
            throw Self.wire(error)
        }
        publish()
        return Empty()
    }

    private func run(_ op: OperationID, _ request: IncomingMessage) async throws(ControlError) {
        switch op {
        case .appsLaunch:
            guard let body = request.body(as: LaunchApp.self), ControlSettings.isBundleID(body.bundleID) else { throw .failed("invalid app") }
            guard await settings().launchableApps.contains(body.bundleID) else {
                throw .notFound("This app isn't in the list of apps devices may open. Add it in MacBridge Settings on the Mac.")
            }
            try await controls.launch(bundleID: body.bundleID)
        case .processesQuit:
            guard let body = request.body(as: QuitApp.self), ControlSettings.isBundleID(body.bundleID) else { throw .failed("invalid app") }
            guard !ControlSettings.neverQuit.contains(body.bundleID.lowercased()), body.bundleID != selfBundleID else {
                throw .unsupported("This app can't be quit from a device.")
            }
            guard controls.runningApps().contains(where: { $0.bundleID == body.bundleID }) else { throw .notFound("That app isn't running.") }
            try controls.quit(bundleID: body.bundleID, force: body.force ?? false)
        case .audioSetVolume:
            guard let body = request.body(as: SetVolume.self), body.value.isFinite, (0...100).contains(body.value) else {
                throw .failed("Volume must be 0–100.")
            }
            try controls.setVolume(body.value)
        case .audioSetMute:
            guard let body = request.body(as: SetMute.self) else { throw .failed("invalid mute") }
            try controls.setMute(body.muted)
        case .audioSetOutput:
            guard let body = request.body(as: SetOutput.self), !body.id.isEmpty, body.id.count <= 200 else { throw .failed("invalid output") }
            guard controls.audioState().outputs.contains(where: { $0.id == body.id }) else { throw .notFound("That output isn't available.") }
            try controls.setOutput(body.id)
        case .mediaKey:
            guard let body = request.body(as: MediaKeyPress.self), let key = MediaKey(rawValue: body.key) else { throw .failed("unknown key") }
            try controls.press(key)
        case .mediaAppCommand:
            guard let body = request.body(as: MediaAppCommand.self), Self.mediaApps[body.app] != nil,
                  let command = MediaKey(rawValue: body.command) else { throw .failed("unknown app or command") }
            guard controls.isInstalled(bundleID: body.app) else { throw .unsupported("\(Self.mediaApps[body.app]!) isn't installed.") }
            try await controls.mediaAppCommand(bundleID: body.app, command: command)
        case .shortcutsRun:
            guard let body = request.body(as: RunShortcut.self), !body.name.isEmpty, body.name.count <= 200 else { throw .failed("invalid name") }
            guard await settings().shortcuts.contains(body.name) else {
                throw .notFound("This Shortcut isn't in the list devices may run. Add it in MacBridge Settings on the Mac.")
            }
            try await controls.runShortcut(body.name)
        default:
            throw .unsupported("unknown operation")
        }
    }

    static func wire(_ error: ControlError) -> WireError {
        switch error {
        case let .osPermissionRequired(permission):
            WireError(code: .osPermissionRequired,
                      message: "MacBridge needs the \(permission) permission on the Mac: System Settings › Privacy & Security › \(permission).",
                      details: ["permission": permission])
        case let .unsupported(text): WireError(code: .unsupported, message: text)
        case let .notFound(text): WireError(code: .invalidInput, message: text)
        case let .failed(text): WireError(code: .invalidInput, message: text)
        }
    }

    // MARK: - State

    /// The topics a device may see, by its grants.
    static func allowedTopics(_ requested: [String], grants: Set<PermissionID>) -> Set<String> {
        Set(requested.filter { topic in
            switch topic {
            case "audio", "media": grants.contains(.mediaControl)
            case "apps": grants.contains(.applicationsLaunch) || grants.contains(.processesSignal) || grants.contains(.processesRead)
            case "shortcuts": grants.contains(.shortcutsExecute)
            default: false
            }
        })
    }

    public func subscribe(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> OperationStream {
        let requested = request.body(as: StateSubscription.self)?.topics ?? []
        let topics = Self.allowedTopics(requested, grants: context.grants)
        let id = UUID()
        let (events, continuation) = AsyncStream.makeStream(of: (any BridgeBody).self, bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = (topics, continuation)
        continuation.onTermination = { _ in Task { await self.remove(id) } }
        startWatching()
        return OperationStream(first: await snapshot(topics), events: events)
    }

    private func remove(_ id: UUID) {
        subscribers[id] = nil
        if subscribers.isEmpty {
            watcher?.cancel()
            watcher = nil
        }
    }

    /// The Mac's settings changed (apps or Shortcuts lists).
    public func settingsChanged() { publish() }

    public var subscriberCount: Int { subscribers.count }

    private func startWatching() {
        guard watcher == nil else { return }
        let changes = controls.changes
        let clock = self.clock
        watcher = Task {
            // Changes from the system, and a refresh every 10 s in case a
            // notification was missed.
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    for await _ in changes { await self.publish() }
                }
                group.addTask {
                    while !Task.isCancelled {
                        try? await clock.sleep(for: 10)
                        await self.publish()
                    }
                }
            }
        }
    }

    private func publish() {
        guard !subscribers.isEmpty else { return }
        Task { await self.send() }
    }

    private func send() async {
        for (_, subscriber) in subscribers {
            subscriber.continuation.yield(await snapshot(subscriber.topics))
        }
    }

    func snapshot(_ topics: Set<String>) async -> StateSnapshot {
        var values: [String: StateItem] = [:]
        if topics.contains("audio") {
            let audio = controls.audioState()
            values["audio.volumeAvailable"] = .bool(audio.volume != nil)
            if let volume = audio.volume { values["audio.volume"] = .number(volume.rounded()) }
            if let muted = audio.muted { values["audio.muted"] = .bool(muted) }
            if let output = audio.outputID { values["audio.output"] = .text(output) }
            values["audio.outputs"] = .rows(audio.outputs.map { ["id": .string($0.id), "label": .string($0.name)] })
        }
        if topics.contains("apps") {
            let running = controls.runningApps()
            let runningIDs = Set(running.map(\.bundleID))
            let launchable = await settings().launchableApps.filter(controls.isInstalled)
            values["apps.launchable"] = .rows(launchable.map { id in
                ["id": .string(id), "label": .string(controls.appName(bundleID: id) ?? id), "running": .bool(runningIDs.contains(id))]
            })
            values["apps.running"] = .rows(running.filter { !ControlSettings.neverQuit.contains($0.bundleID.lowercased()) && $0.bundleID != selfBundleID }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { ["id": .string($0.bundleID), "label": .string($0.name)] })
        }
        if topics.contains("shortcuts") {
            values["shortcuts.list"] = .rows(await settings().shortcuts.map { ["id": .string($0), "label": .string($0)] })
        }
        if topics.contains("media") {
            values["media.apps"] = .rows(Self.mediaApps.filter { controls.isInstalled(bundleID: $0.key) }
                .sorted { $0.value < $1.value }
                .map { ["id": .string($0.key), "label": .string($0.value)] })
        }
        return StateSnapshot(values: values)
    }
}
