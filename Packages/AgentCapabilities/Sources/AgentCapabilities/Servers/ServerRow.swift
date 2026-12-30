import BridgeProtocol
import Darwin
import Foundation

/// One row of the Running Servers card and its details sheet (design V16).
struct ServerRow: Sendable {
    var fields: [String: ParamValue]
    var isServer: Bool
    var restarting: Bool
    var started: Int
    var firstPort: UInt16?

    // MARK: - Rows

    /// Servers first, then apps and macOS, each by port; a server that is
    /// restarting keeps its row (and its id) until it's back.
    static func rows(_ servers: [ListeningServer], restarts: [ListeningServer], cpu: [String: Double], now: Date,
                     home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [ServerRow] {
        var used: Set<String> = []
        func uniqueID(_ server: ListeningServer) -> String {
            let id = stableID(server)
            return used.insert(id).inserted ? id : server.id
        }
        let byPort: (ListeningServer, ListeningServer) -> Bool = { ($0.ports.first ?? 0, $0.pid) < ($1.ports.first ?? 0, $1.pid) }
        var rows = servers.sorted(by: byPort).map { server in
            row(server, id: uniqueID(server), cpu: cpu[server.id], restarting: false, now: now, home: home)
        }
        rows += restarts.sorted(by: byPort).map { server in
            row(server, id: uniqueID(server), cpu: nil, restarting: true, now: now, home: home)
        }
        // Servers by port, the restarting one in its old place; then the rest.
        let servers = rows.filter(\.isServer).sorted { ($0.firstPort ?? 0) < ($1.firstPort ?? 0) }
        return servers + rows.filter { !$0.isServer }
    }

    /// Same folder and command: the same server after a restart.
    static func restartKey(_ server: ListeningServer) -> String? {
        guard let source = server.restart else { return nil }
        return "cmd:" + fnv1a(source.folder + "\u{0}" + source.arguments.joined(separator: "\u{0}"))
    }

    /// Kept across a restart when the Mac can run it again; else the process.
    static func stableID(_ server: ListeningServer) -> String { restartKey(server) ?? server.id }

    static func row(_ server: ListeningServer, id: String, cpu: Double?, restarting: Bool, now: Date,
                    home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> ServerRow {
        let isServer = ServerScanner.isDevServer(path: server.path, name: server.name)
        let label = label(server, home: home)
        let started = Date(timeIntervalSince1970: TimeInterval(server.started))
        let ports = server.ports.map { ":\($0)" }
        let shortPorts = ports.first.map { ports.count > 1 ? "\($0) +\(ports.count - 1)" : $0 } ?? ""
        let detail = restarting
            ? String(localized: "Opening Terminal on the Mac")
            : [shortPorts, server.name, ageText(started, now: now)].filter { !$0.isEmpty }.joined(separator: " · ")
        var fields: [String: ParamValue] = [
            "id": .string(id),
            "ref": .string(server.id),
            "label": .string(label),
            "detail": .string(detail),
            "kindSymbol": .string(kindSymbol(server, isServer: isServer)),
            "scopeSymbol": .string(server.network ? "network" : "laptopcomputer"),
            "scopeTone": .string(server.network ? "label" : "secondary"),
            "scopeSpoken": .string(server.network ? String(localized: "reachable on the network") : String(localized: "only on this Mac")),
            "scope": .string(server.network ? String(localized: "Network") : String(localized: "This Mac")),
            "canRestart": .bool(server.restart != nil && isServer),
            "canStop": .bool(isServer),
            "idle": .bool(!restarting),
            "restarting": .bool(restarting),
            "group": .string(isServer ? String(localized: "Servers") : String(localized: "Apps and macOS")),
            "spoken": .string(spoken(label: label, ports: server.ports, network: server.network, started: started,
                                     restarting: restarting, now: now)),
            // The details sheet (V16Details).
            "ports": .string(ports.joined(separator: ", ")),
            "reach": .string(server.network ? String(localized: "Your network") : String(localized: "This Mac only")),
            "reachNote": .string(server.network
                ? String(localized: "Other devices on your network can open it.")
                : String(localized: "Only apps on this Mac can open it.")),
            "program": .string(server.name),
            "startedFrom": .string(server.restart != nil ? String(localized: "Terminal") : String(localized: "Background service")),
            "startedAgo": .string(startedAgo(started, now: now)),
            "type": .string(typeText(server, isServer: isServer)),
            "note": .string(note(server, isServer: isServer)),
        ]
        if !restarting, let usage = usage(server.pid) {
            fields["memory"] = .string(ByteCountFormatter.string(fromByteCount: Int64(usage.resident), countStyle: .memory))
            if let cpu { fields["cpu"] = .string(String(format: "%.1f%%", cpu)) }
        }
        return ServerRow(fields: fields, isServer: isServer, restarting: restarting, started: server.started,
                         firstPort: server.ports.first)
    }

    // MARK: - Text

    /// The folder's name ("my-app"), or the program's when it runs in the
    /// home folder or `/`.
    static func label(_ server: ListeningServer, home: String) -> String {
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

    /// "Just now", "12 min ago", "3 h ago", "2 d ago".
    static func startedAgo(_ started: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(started))
        switch seconds {
        case ..<60: return String(localized: "Just now")
        case ..<3600: return String(localized: "\(Int(seconds / 60)) min ago")
        case ..<86_400: return String(localized: "\(Int(seconds / 3600)) h ago")
        default: return String(localized: "\(Int(seconds / 86_400)) d ago")
        }
    }

    /// "my-app, port 5173 and 24678, reachable on the network, running for 12 minutes".
    static func spoken(label: String, ports: [UInt16], network: Bool, started: Date, restarting: Bool, now: Date) -> String {
        let numbers = ListFormatter.localizedString(byJoining: ports.map(String.init))
        let portText = ports.count == 1 ? String(localized: "port \(numbers)") : String(localized: "ports \(numbers)")
        let reach = network ? String(localized: "reachable on the network") : String(localized: "only on this Mac")
        if restarting { return [label, String(localized: "restarting")].joined(separator: ", ") }
        let minutes = Int(max(0, now.timeIntervalSince(started)) / 60)
        let running: String = switch minutes {
        case 0: String(localized: "just started")
        case ..<60: String(localized: "running for \(minutes) minutes")
        case ..<1440: String(localized: "running for \(minutes / 60) hours")
        default: String(localized: "running for \(minutes / 1440) days")
        }
        return [label, portText, reach, running].joined(separator: ", ")
    }

    static let webPrograms: Set<String> = ["node", "python", "python3", "deno", "bun", "ruby", "php", "java", "go", "dotnet",
                                           "uvicorn", "gunicorn", "hugo", "vite", "next-server", "rails", "puma"]
    static let databases: Set<String> = ["postgres", "postmaster", "mysqld", "mariadbd", "redis-server", "mongod",
                                         "memcached", "clickhouse", "cockroach"]

    /// Web (`macwindow`), database (`cylinder.split.1x2`), else a terminal;
    /// in All ports an app (`app`) or part of macOS (`gearshape`).
    static func kindSymbol(_ server: ListeningServer, isServer: Bool) -> String {
        guard isServer else { return server.path.contains(".app/") ? "app" : "gearshape" }
        let name = server.name.lowercased()
        if databases.contains(name) { return "cylinder.split.1x2" }
        if webPrograms.contains(name) || name.hasPrefix("python") { return "macwindow" }
        return "apple.terminal"
    }

    static func typeText(_ server: ListeningServer, isServer: Bool) -> String {
        if isServer { return databases.contains(server.name.lowercased()) ? String(localized: "Database") : String(localized: "Server") }
        return server.path.contains(".app/") ? String(localized: "App") : String(localized: "macOS")
    }

    static func note(_ server: ListeningServer, isServer: Bool) -> String {
        if !isServer { return String(localized: "Only servers can be stopped here.") }
        if server.restart == nil { return String(localized: "Background services can’t be restarted from here.") }
        return ""
    }

    // MARK: - Usage

    /// Resident memory and total CPU time (ns) of one process.
    static func usage(_ pid: Int32) -> (resident: UInt64, cpuNanos: UInt64)? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { return nil }
        // CPU times are in Mach time units (not ns on Apple silicon).
        let ticks = info.pti_total_user + info.pti_total_system
        let nanos = ticks.multipliedReportingOverflow(by: UInt64(timebase.numer)).partialValue / UInt64(max(1, timebase.denom))
        return (info.pti_resident_size, nanos)
    }

    nonisolated(unsafe) private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// A short stable hash for ids (FNV-1a, 64-bit).
    static func fnv1a(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
