import AgentRuntime
import BridgeCore
import BridgeProtocol
import Foundation

/// The control deck (FR-06, FR-07): actions with their policies, and the
/// state widgets bind to (a `StateProvider` for `StateHub`). Each topic
/// needs the grant its controls need, so a device only sees what it may use.
public actor ControlsHandler: OperationHandler, StateProvider {
    public static let mediaApps = ["com.apple.Music": "Music", "com.spotify.client": "Spotify"]
    /// What Now Playing's Open Music opens.
    public static let musicApp = "com.apple.Music"

    private let controls: any SystemControls
    private let settings: @Sendable () async -> ControlSettings
    private let selfBundleID: String?
    private let clock: any BridgeClock
    public nonisolated let changes: AsyncStream<Void>
    private let changed: AsyncStream<Void>.Continuation
    private var watcher: Task<Void, Never>?
    /// The last song read, and when (uptime seconds): AppleScript is asked
    /// at most every `nowPlayingInterval`, and after each media action.
    private var nowPlaying: (at: TimeInterval, value: NowPlaying?)?
    static let nowPlayingInterval: TimeInterval = 5
    /// The current song's album cover, read once per song (`artworkChecked`
    /// is the song key last asked), served by `media.artwork`.
    private var artwork: NowPlayingArtwork?
    /// App icons sent to devices, by bundle ID (at most `iconCacheSize`).
    private var icons: [String: Data] = [:]
    static let iconCacheSize = 64
    private var artworkChecked: String?
    /// The song being read now, if any, and when it started.
    private var songRead: (task: Task<Void, Never>, at: TimeInterval, id: Int)?
    private var songReads = 0
    /// When the last media action ran (uptime seconds): a read that started
    /// before it may show the old state, so it doesn't count as fresh.
    private var mediaActionAt: TimeInterval = -.infinity
    /// Reads again shortly after a media action, until the player has switched.
    private var rechecks: Task<Void, Never>?
    /// After Play, Pause or a skip: players take a moment to report the change.
    static let recheckDelays: [Duration] = [.milliseconds(300), .milliseconds(700), .milliseconds(1500), .milliseconds(2000)]

    public init(controls: any SystemControls, settings: @escaping @Sendable () async -> ControlSettings,
                selfBundleID: String? = Bundle.main.bundleIdentifier, clock: any BridgeClock = SystemClock()) {
        self.controls = controls
        self.settings = settings
        self.selfBundleID = selfBundleID
        self.clock = clock
        (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let systemChanges = controls.changes
        let changed = self.changed
        watcher = Task {
            for await _ in systemChanges { changed.yield() }
        }
    }

    public nonisolated var topics: [String: Set<PermissionID>] {
        [
            "audio": [.mediaControl],
            "media": [.mediaControl],
            "apps": [.applicationsLaunch, .processesSignal, .processesRead],
            "shortcuts": [.shortcutsExecute],
        ]
    }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.appsLaunch, kind: .command, permission: .applicationsLaunch, allowedWhileLocked: false,
                            rateLimit: RateLimit(5, per: 60)),
            OperationPolicy(.processesQuit, kind: .command, permission: .processesSignal, allowedWhileLocked: false,
                            requiresConfirmation: true, rateLimit: RateLimit(1, per: 5)),
            OperationPolicy(.audioSetVolume, kind: .command, permission: .mediaControl, continuous: true),
            OperationPolicy(.audioSetMute, kind: .command, permission: .mediaControl),
            OperationPolicy(.audioSetOutput, kind: .command, permission: .mediaControl),
            OperationPolicy(.audioSetDeviceVolume, kind: .command, permission: .mediaControl, continuous: true),
            OperationPolicy(.mediaKey, kind: .command, permission: .mediaControl),
            OperationPolicy(.mediaAppCommand, kind: .command, permission: .mediaControl),
            OperationPolicy(.mediaArtwork, kind: .read, permission: .mediaControl),
            // Any of the apps topic's permissions (checked in `iconAnswer`); its
            // own limit, so a list's icons don't use up the device's reads.
            OperationPolicy(.appsIcon, kind: .read, permission: nil, rateLimit: RateLimit(120, per: 10), continuous: true),
            OperationPolicy(.shortcutsRun, kind: .command, permission: .shortcutsExecute, allowedWhileLocked: false),
        ]
    }

    public func availability(of op: OperationID) async -> Availability {
        switch op {
        case .mediaKey: controls.accessibilityTrusted ? .available : .osPermissionRequired
        case .audioSetVolume: controls.audioState().volume == nil ? .unsupported : .available
        case .audioSetDeviceVolume: controls.audioState().outputs.contains(where: \.hasVolume) ? .available : .unsupported
        case .audioSetMute: controls.audioState().muted == nil ? .unsupported : .available
        case .mediaAppCommand: Self.mediaApps.keys.contains(where: controls.isInstalled) ? .available : .unsupported
        default: .available
        }
    }

    public func missingOSPermission(for op: OperationID) async -> String? {
        guard op == .mediaKey, !controls.accessibilityTrusted else { return nil }
        // Shows macOS's own "MacBridge would like to control this computer"
        // prompt on the Mac, once per launch.
        controls.requestAccessibility()
        return "Accessibility"
    }

    // MARK: - Commands

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        guard let op = request.header.op else {
            Log.controls.error("Control request without an operation")
            throw WireError(code: .invalidInput, message: "Missing operation.")
        }
        let device = context.deviceID?.uuidString ?? "local"
        if op == .mediaArtwork { return try artworkAnswer(request, device: device) }
        if op == .appsIcon { return try await iconAnswer(request, context: context, device: device) }
        let started = Date()
        do throws(ControlError) {
            try await run(op, request)
        } catch {
            let seconds = Date().timeIntervalSince(started)
            switch error {
            case let .osPermissionRequired(permission):
                Log.controls.notice("\(op.rawValue, privacy: .public) from \(device, privacy: .public) refused: macOS \(permission, privacy: .public) permission missing")
            case let .failed(text):
                Log.controls.error("\(op.rawValue, privacy: .public) from \(device, privacy: .public) failed after \(seconds, format: .fixed(precision: 3), privacy: .public) s: \(text, privacy: .public)")
            case let .notFound(text), let .unsupported(text):
                Log.controls.info("\(op.rawValue, privacy: .public) from \(device, privacy: .public) not done: \(text, privacy: .public)")
            }
            throw Self.wire(error)
        }
        Log.controls.info("\(op.rawValue, privacy: .public) from \(device, privacy: .public) ok in \(Date().timeIntervalSince(started), format: .fixed(precision: 3), privacy: .public) s")
        // Read the song again soon, keeping the last one meanwhile (no "Not playing" flash).
        if op == .mediaKey || op == .mediaAppCommand {
            mediaActionAt = clock.now
            if let current = nowPlaying { nowPlaying = (-.infinity, current.value) }
            recheckSong()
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
            Log.controls.debug("Launching \(body.bundleID)")
            try await controls.launch(bundleID: body.bundleID)
        case .processesQuit:
            guard let body = request.body(as: QuitApp.self), ControlSettings.isBundleID(body.bundleID) else { throw .failed("invalid app") }
            guard !ControlSettings.neverQuit.contains(body.bundleID.lowercased()), body.bundleID != selfBundleID else {
                throw .unsupported("This app can't be quit from a device.")
            }
            guard controls.runningApps().contains(where: { $0.bundleID == body.bundleID }) else { throw .notFound("That app isn't running.") }
            Log.controls.debug("Quitting \(body.bundleID) (force: \(body.force ?? false, privacy: .public))")
            try controls.quit(bundleID: body.bundleID, force: body.force ?? false)
        case .audioSetVolume:
            guard let body = request.body(as: SetVolume.self), body.value.isFinite, (0...100).contains(body.value) else {
                throw .failed("Volume must be 0–100.")
            }
            Log.controls.debug("Setting volume to \(body.value, privacy: .public)")
            try controls.setVolume(body.value)
        case .audioSetMute:
            guard let body = request.body(as: SetMute.self) else { throw .failed("invalid mute") }
            Log.controls.debug("Setting mute to \(body.muted, privacy: .public)")
            try controls.setMute(body.muted)
        case .audioSetOutput:
            guard let body = request.body(as: SetOutput.self), !body.id.isEmpty, body.id.count <= 200 else { throw .failed("invalid output") }
            guard controls.audioState().outputs.contains(where: { $0.id == body.id }) else { throw .notFound("Couldn’t switch. Is it on?") }
            Log.controls.debug("Switching audio output to \(body.id)")
            try controls.setOutput(body.id)
        case .audioSetDeviceVolume:
            guard let body = request.body(as: SetDeviceVolume.self), !body.id.isEmpty, body.id.count <= 200 else { throw .failed("invalid output") }
            guard body.value.isFinite, (0...100).contains(body.value) else { throw .failed("Volume must be 0–100.") }
            guard let output = controls.audioState().outputs.first(where: { $0.id == body.id }) else { throw .notFound("That output isn't available.") }
            guard output.hasVolume else { throw .unsupported(output.volumeNote + ".") }
            Log.controls.debug("Setting the volume of output \(body.id) to \(body.value, privacy: .public)")
            try controls.setDeviceVolume(body.id, body.value)
        case .mediaKey:
            guard let body = request.body(as: MediaKeyPress.self), let key = MediaKey(rawValue: body.key) else { throw .failed("unknown key") }
            Log.controls.debug("Pressing media key \(key.rawValue, privacy: .public)")
            try controls.press(key)
        case .mediaAppCommand:
            guard let body = request.body(as: MediaAppCommand.self), Self.mediaApps[body.app] != nil else { throw .failed("unknown app or command") }
            guard controls.isInstalled(bundleID: body.app) else { throw .unsupported("\(Self.mediaApps[body.app]!) isn't installed.") }
            if body.command == "open" {
                // Opens the app without playing (Now Playing's Open Music).
                Log.controls.debug("Opening \(body.app, privacy: .public) for Now Playing")
                try await controls.launch(bundleID: body.app)
                return
            }
            guard let command = MediaKey(rawValue: body.command) else { throw .failed("unknown app or command") }
            Log.controls.debug("Sending \(command.rawValue, privacy: .public) to \(body.app, privacy: .public)")
            try await controls.mediaAppCommand(bundleID: body.app, command: command)
        case .shortcutsRun:
            guard let body = request.body(as: RunShortcut.self), !body.name.isEmpty, body.name.count <= 200 else { throw .failed("invalid name") }
            guard await settings().shortcuts.contains(body.name) else {
                throw .notFound("This Shortcut isn't in the list devices may run. Add it in MacBridge Settings on the Mac.")
            }
            Log.controls.debug("Running Shortcut \(body.name)")
            try await controls.runShortcut(body.name)
        default:
            throw .unsupported("unknown operation")
        }
    }

    /// `media.artwork`: the cover named by `media.artworkID`, if it is still the current one.
    private func artworkAnswer(_ request: IncomingMessage, device: String) throws(WireError) -> any BridgeBody {
        guard let body = request.body(as: ArtworkRequest.self), !body.id.isEmpty, body.id.count <= 32 else {
            throw WireError(code: .invalidInput, message: "Missing picture id.")
        }
        guard let artwork, artwork.key == body.id else {
            Log.controls.debug("Album cover \(body.id, privacy: .public) asked by \(device, privacy: .public) is no longer current")
            throw WireError(code: .invalidInput, message: "That picture is no longer current.")
        }
        Log.controls.debug("Album cover \(body.id, privacy: .public) sent to \(device, privacy: .public) (\(artwork.jpeg.count, privacy: .public) bytes)")
        return Artwork(id: body.id, jpeg: artwork.jpeg)
    }

    /// An app's icon, only for an app the device can see in Open Apps or
    /// Running Apps (not a way to ask which apps are installed).
    private func iconAnswer(_ request: IncomingMessage, context: RequestContext, device: String) async throws(WireError) -> any BridgeBody {
        let allowed = topics["apps"] ?? []
        guard context.deviceID == nil || !context.grants.isDisjoint(with: allowed) else {
            throw WireError(code: .permissionNotGranted, message: "This device can’t see the Mac’s apps.")
        }
        guard let body = request.body(as: ArtworkRequest.self), !body.id.isEmpty, body.id.count <= 255 else {
            throw WireError(code: .invalidInput, message: "Missing app.")
        }
        let id = body.id
        if let png = icons[id] { return Artwork(id: id, jpeg: png) }
        let listed = await settings().launchableApps.contains(id) || controls.runningApps().contains { $0.bundleID == id }
        guard listed, let png = controls.appIcon(bundleID: id), png.count <= Artwork.maxBytes else {
            Log.controls.debug("No icon for \(id, privacy: .public) asked by \(device, privacy: .public)")
            throw WireError(code: .unsupported, message: "No icon for that app.")
        }
        if icons.count >= Self.iconCacheSize { icons.removeAll() }
        icons[id] = png
        Log.controls.debug("Icon of \(id, privacy: .public) sent to \(device, privacy: .public) (\(png.count, privacy: .public) bytes)")
        return Artwork(id: id, jpeg: png)
    }

    /// Reads the cover once per song; the id is "" when it has none.
    /// The cover's id once it has been read. A new song's cover is read in
    /// the background (a second helper run of up to 2 s), so the state
    /// answers at once and is sent again when the cover is ready.
    private func artworkID(for song: NowPlaying?) -> String {
        guard let song else { return "" }
        let key = song.artworkKey
        if artworkChecked != key {
            artworkChecked = key
            artwork = nil
            Task { await self.loadArtwork(key) }
        }
        return artwork?.key == key ? key : ""
    }

    private func loadArtwork(_ key: String) async {
        let read = await controls.nowPlayingArtwork()
        guard artworkChecked == key, let read, read.key == key else { return }
        artwork = read
        Log.controls.debug("Album cover read for the current song (\(read.jpeg.count, privacy: .public) bytes)")
        publish()
    }

    /// Now Playing with no song: "ready" while Music or Spotify is open, else "closed".
    static func idleState(running: Set<String>) -> (state: String, status: String) {
        if let open = mediaApps.filter({ running.contains($0.key) }).map(\.value).sorted().first {
            return ("ready", "\(open) is open")
        }
        return ("closed", "No music app is open")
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

    /// The Mac's settings changed (apps or Shortcuts lists).
    public func settingsChanged() {
        Log.controls.info("Control settings changed")
        changed.yield()
    }

    private func publish() { changed.yield() }

    /// The last song read. A state answer never waits for the Now Playing
    /// helper (it can take seconds, and the state hub gives each topic 3 s):
    /// when the reading is older than `nowPlayingInterval`, one read starts
    /// in the background and the state is sent again if the song changed.
    private func currentSong() -> NowPlaying? {
        let now = clock.now
        let stale = nowPlaying.map { now - $0.at >= Self.nowPlayingInterval } ?? true
        if let running = songRead, now - running.at > Self.songReadTimeout {
            // A read that never ended (an app not answering): allow a new one.
            Log.controls.error("Now playing read still running after \(Int(now - running.at), privacy: .public) s; starting another")
            running.task.cancel()
            songRead = nil
        }
        if stale, songRead == nil {
            let controls = self.controls
            songReads += 1
            let id = songReads
            songRead = (Task { [weak self] in
                let song = await controls.nowPlaying()
                await self?.songWasRead(song, id: id, started: now)
            }, now, id)
        }
        return nowPlaying?.value
    }

    static let songReadTimeout: TimeInterval = 15

    /// Reads the song a few times over the next 4.5 s; each read that finds
    /// a change sends the state at once (Play becoming Pause on the iPhone).
    private func recheckSong() {
        rechecks?.cancel()
        rechecks = Task { [weak self] in
            for delay in Self.recheckDelays {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                await self.readSongNow()
            }
        }
    }

    private func readSongNow() {
        if let current = nowPlaying { nowPlaying = (-.infinity, current.value) }
        _ = currentSong()
    }

    private func songWasRead(_ song: NowPlaying?, id: Int, started: TimeInterval) {
        // A read given up on (above) that ends late doesn't clear the new one.
        if songRead?.id == id { songRead = nil }
        let first = nowPlaying == nil
        let changed = first || song != nowPlaying?.value
        // Started before the last media action: may be the old state, so read again next time.
        nowPlaying = (started < mediaActionAt ? -.infinity : clock.now, song)
        guard changed else { return }
        Log.controls.debug("Now playing changed: \(song == nil ? "nothing" : "a song in \(song!.app)", privacy: .public)")
        publish()
    }

    /// Volume for Now Playing: one row with the slider and mute when the
    /// current output's volume can be set, else one row with the sentence
    /// that says where to change it. A list of 0 or 1 rows is how a level-2
    /// widget shows one or the other: `StackNode.when` reads options, not state.
    static func volumeState(_ audio: AudioState) -> [String: StateItem] {
        let current = audio.outputs.first { $0.id == audio.outputID }
        if let volume = audio.volume {
            var row: [String: ParamValue] = ["id": .string(audio.outputID ?? ""), "volume": .number(volume.rounded())]
            if let muted = audio.muted { row["muted"] = .bool(muted) }
            return ["audio.volumeControl": .rows([row]), "audio.volumeNote": .rows([]), "audio.volumeFixedText": .text("")]
        }
        let note = current?.volumeNote ?? "Volume is set on the output"
        return ["audio.volumeControl": .rows([]), "audio.volumeNote": .rows([["id": .string(audio.outputID ?? ""), "label": .string(note)]]),
                "audio.volumeFixedText": .text(note)]
    }

    public func values(for topic: String) async -> [String: StateItem] {
        await snapshot([topic]).values
    }

    func snapshot(_ topics: Set<String>) async -> StateSnapshot {
        var values: [String: StateItem] = [:]
        if topics.contains("audio") {
            let audio = controls.audioState()
            values["audio.volumeAvailable"] = .bool(audio.volume != nil)
            if let volume = audio.volume { values["audio.volume"] = .number(volume.rounded()) }
            if let muted = audio.muted { values["audio.muted"] = .bool(muted) }
            if let output = audio.outputID { values["audio.output"] = .text(output) }
            values["audio.outputs"] = .rows(audio.outputs.map { $0.row(currentID: audio.outputID) })
            for (key, item) in Self.volumeState(audio) { values[key] = item }
        }
        if topics.contains("apps") {
            let running = controls.runningApps()
            let runningIDs = Set(running.map(\.bundleID))
            let launchable = await settings().launchableApps.filter(controls.isInstalled)
            values["apps.launchable"] = .rows(launchable.map { id in
                ["id": .string(id), "label": .string(controls.appName(bundleID: id) ?? id), "running": .bool(runningIDs.contains(id)),
                 "notRunning": .bool(!runningIDs.contains(id)),
                 "status": .string(runningIDs.contains(id) ? "Running" : "Not running")]
            })
            values["apps.running"] = .rows(running.filter { !ControlSettings.neverQuit.contains($0.bundleID.lowercased()) && $0.bundleID != selfBundleID }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { ["id": .string($0.bundleID), "label": .string($0.name)] })
        }
        if topics.contains("shortcuts") {
            values["shortcuts.list"] = .rows(await settings().shortcuts.map { ["id": .string($0), "label": .string($0)] })
        }
        if topics.contains("media") {
            let runningIDs = Set(controls.runningApps().map(\.bundleID))
            values["media.apps"] = .rows(Self.mediaApps.filter { controls.isInstalled(bundleID: $0.key) }
                .sorted { $0.value < $1.value }
                .map { ["id": .string($0.key), "label": .string($0.value), "running": .bool(runningIDs.contains($0.key)),
                        "status": .string(runningIDs.contains($0.key) ? "Open" : "Closed")] })
            let song = currentSong()
            values["media.title"] = .text(song?.title ?? "Not Playing")
            values["media.artist"] = .text(song?.artist ?? "")
            // The player's name: Music, Spotify, or a browser playing a video.
            values["media.app"] = .text(song.flatMap { $0.app.isEmpty ? nil : Self.mediaApps[$0.app] ?? controls.appName(bundleID: $0.app) } ?? "")
            values["media.playing"] = .bool(song?.playing ?? false)
            // Level 3 (design WMedia): which buttons show, the reason line, the cover.
            values["media.hasSong"] = .bool(song != nil)
            if let song {
                values["media.state"] = .text(song.playing ? "playing" : "paused")
                values["media.status"] = .text("")
            } else {
                let idle = Self.idleState(running: runningIDs)
                values["media.state"] = .text(idle.state)
                values["media.status"] = .text(idle.status)
            }
            values["media.canOpen"] = .bool(controls.isInstalled(bundleID: Self.musicApp))
            values["media.artworkID"] = .text(artworkID(for: song))
        }
        return StateSnapshot(values: values)
    }
}
