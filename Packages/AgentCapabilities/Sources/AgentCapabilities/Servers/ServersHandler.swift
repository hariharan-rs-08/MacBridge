import AgentRuntime
import BridgeProtocol
import Darwin
import Foundation

/// Running Servers (2026-12-29): the `servers` topic and Stop / Restart.
///
/// - `servers.list`: dev servers (`ServerScanner.isDevServer`); `servers.all`:
///   every listening process of this user. Rows: `id` ("pid:start"),
///   `label` (folder name, or the program's), `detail` ("node · :5173 ·
///   2 h"), `scope` ("Network" / "This Mac"), `canRestart`.
/// - `servers.count`: how many dev servers.
///
/// Scans every 5 s while a device has asked in the last 25 s, and sends the
/// state only when a row changed.
public actor ServersHandler: OperationHandler, StateProvider {
    public nonisolated let changes: AsyncStream<Void>
    private let changed: AsyncStream<Void>.Continuation
    private let scan: @Sendable () -> [ListeningServer]
    private let folder: URL
    private var last: (at: Date, servers: [ListeningServer])?
    private var watchedAt = Date.distantPast
    private var poller: Task<Void, Never>?

    static let interval: Duration = .seconds(5)
    static let watchWindow: TimeInterval = 25
    /// Waiting for a stopped server to end before it runs again.
    static let exitWait: Duration = .seconds(5)

    public init(scan: @escaping @Sendable () -> [ListeningServer] = { ServerScanner.scan(everything: true) },
                folder: URL = ServersHandler.defaultFolder) {
        self.scan = scan
        self.folder = folder
        (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    deinit { poller?.cancel() }

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacBridge", isDirectory: true)
            .appendingPathComponent("Servers", isDirectory: true)
    }

    public nonisolated var topics: [String: Set<PermissionID>] { ["servers": [.developerStatusRead]] }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.serversStop, kind: .command, permission: .processesSignal, allowedWhileLocked: false,
                            requiresConfirmation: true, rateLimit: RateLimit(5, per: 10)),
            OperationPolicy(.serversRestart, kind: .command, permission: .processesSignal, allowedWhileLocked: false,
                            requiresConfirmation: true, rateLimit: RateLimit(5, per: 10)),
        ]
    }

    public func availability(of op: OperationID) async -> Availability { .available }

    // MARK: - State

    public func values(for topic: String) async -> [String: StateItem] {
        guard topic == "servers" else { return [:] }
        watchedAt = Date()
        startPolling()
        let servers = current()
        let dev = servers.filter { ServerScanner.isDevServer(path: $0.path, name: $0.name) }
        let now = Date()
        return [
            "servers.list": .rows(dev.map { Self.row($0, now: now) }),
            "servers.all": .rows(servers.map { Self.row($0, now: now) }),
            "servers.count": .number(Double(dev.count)),
        ]
    }

    /// The last scan if it's under 2 s old, else a new one.
    private func current() -> [ListeningServer] {
        if let last, Date().timeIntervalSince(last.at) < 2 { return last.servers }
        let servers = scan()
        last = (Date(), servers)
        return servers
    }

    private func startPolling() {
        guard poller == nil else { return }
        Log.servers.debug("Watching listening servers")
        poller = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.interval)
                guard let self, await self.pollOnce() else { break }
            }
        }
    }

    /// One scan; false once no device has asked for a while (polling stops).
    private func pollOnce() -> Bool {
        guard Date().timeIntervalSince(watchedAt) < Self.watchWindow else {
            Log.servers.debug("No device watching servers: scanning stops")
            poller = nil
            return false
        }
        let before = last?.servers.map(Self.signature)
        let servers = scan()
        last = (Date(), servers)
        if servers.map(Self.signature) != before { changed.yield() }
        return true
    }

    /// What a row shows, apart from its age (which changes every minute).
    static func signature(_ server: ListeningServer) -> String {
        "\(server.id)|\(server.ports)|\(server.network)|\(server.restart != nil)|\(server.folder ?? "")"
    }

    static func row(_ server: ListeningServer, now: Date) -> [String: ParamValue] {
        let ports = server.ports.map { ":\($0)" }.joined(separator: ", ")
        let age = ageText(Date(timeIntervalSince1970: TimeInterval(server.started)), now: now)
        return [
            "id": .string(server.id),
            "label": .string(label(server)),
            "detail": .string([server.name, ports, age].filter { !$0.isEmpty }.joined(separator: " · ")),
            "scope": .string(server.network ? String(localized: "Network") : String(localized: "This Mac")),
            "canRestart": .bool(server.restart != nil),
        ]
    }

    /// The folder's name ("my-app"), or the program's when it runs in the
    /// home folder or `/`.
    static func label(_ server: ListeningServer, home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        guard let folder = server.folder, folder != "/", folder != home, folder != home + "/" else { return server.name }
        return URL(fileURLWithPath: folder).lastPathComponent
    }

    static func ageText(_ started: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(started))
        switch seconds {
        case ..<60: return String(localized: "just started")
        case ..<3600: return String(localized: "\(Int(seconds / 60)) min")
        case ..<86_400: return String(localized: "\(Int(seconds / 3600)) h")
        default: return String(localized: "\(Int(seconds / 86_400)) d")
        }
    }

    // MARK: - Stop and Restart

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        let op = request.header.op
        guard let body = request.body(as: ServerRef.self) else { throw WireError(code: .invalidInput, message: "Missing server.") }
        // Scan again: the row must still be this same process (pid and start time).
        let servers = scan()
        last = (Date(), servers)
        guard let server = servers.first(where: { $0.id == body.id }) else {
            Log.servers.info("\(op?.rawValue ?? "", privacy: .public) of \(body.id, privacy: .public): no longer running")
            throw WireError(code: .invalidInput, message: "That server is no longer running.")
        }
        let restarting = op == .serversRestart
        if restarting, server.restart == nil {
            throw WireError(code: .unsupported, message: "This server wasn’t started from a terminal, so MacBridge can only stop it.")
        }
        let stopped = Self.stop(server)
        Log.servers.info("Stopping \(server.name, privacy: .public) (pid \(server.pid, privacy: .public), \(stopped.count, privacy: .public) processes signalled)")
        if restarting, let source = server.restart {
            let ended = await Self.waitForExit(stopped)
            if !ended { Log.servers.notice("\(server.name, privacy: .public) still running after 5 s; restarting anyway") }
            do {
                let script = try restartScript(source, label: Self.label(server))
                await MainActor.run { TerminalScript.open(script) }
                Log.servers.info("Restarted \(server.name, privacy: .public) in Terminal")
            } catch {
                Log.servers.error("Couldn't write the restart script: \(error.localizedDescription, privacy: .public)")
                throw WireError(code: .failed, message: "The server stopped, but MacBridge couldn’t start it again.")
            }
        }
        changed.yield()
        return Empty()
    }

    /// SIGTERM to the command typed in the shell and what it started (its
    /// job's process group), never the shell or MacBridge; otherwise to the
    /// server alone. Returns the processes to wait for.
    static func stop(_ server: ListeningServer) -> [Int32] {
        let own = getpgrp()
        if let source = server.restart {
            let group = source.processGroup
            if group > 1, group != source.shellProcessGroup, group != own {
                killpg(group, SIGTERM)
            } else {
                kill(source.pid, SIGTERM)
            }
            // The server may have left the group (setsid): it was checked above, so stop it too.
            if server.pid != source.pid { kill(server.pid, SIGTERM) }
            return Array(Set([source.pid, server.pid]))
        }
        kill(server.pid, SIGTERM)
        return [server.pid]
    }

    /// True once every process has ended, false after `exitWait`.
    static func waitForExit(_ pids: [Int32]) async -> Bool {
        let deadline = ContinuousClock.now + exitWait
        while ContinuousClock.now < deadline {
            if pids.allSatisfy({ kill($0, 0) == -1 && errno == ESRCH }) { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func restartScript(_ source: RestartSource, label: String) throws -> URL {
        Self.pruneScripts(in: folder)
        return try TerminalScript.write(Self.restartBody(source, label: label), named: "restart-\(source.pid).command",
                                        in: folder, note: "Running Servers › Restart")
    }

    static func restartBody(_ source: RestartSource, label: String) -> String {
        """
        echo \(TerminalScript.quote(String(localized: "Restarting \(label) (from MacBridge)…")))
        cd \(TerminalScript.quote(source.folder)) || exit 1
        \(source.arguments.map(TerminalScript.quote).joined(separator: " "))
        """
    }

    /// Restart scripts older than an hour (Terminal has long read them).
    static func pruneScripts(in folder: URL) {
        let old = Date().addingTimeInterval(-3600)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "command" {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < old { try? FileManager.default.removeItem(at: file) }
        }
    }
}
