import Darwin
import Foundation

/// A process of this user with listening TCP sockets (Running Servers).
public struct ListeningServer: Sendable, Equatable {
    public var pid: Int32
    /// Start time (seconds since 1970): with the pid, names this process only.
    public var started: Int
    public var name: String
    public var path: String
    /// The working folder, if readable.
    public var folder: String?
    public var ports: [UInt16]
    /// Listens on all interfaces or a network address, not only localhost.
    public var network: Bool
    /// The command to stop and run again, when it was started from a shell.
    public var restart: RestartSource?

    public var id: String { "\(pid):\(started)" }
}

/// The command typed in a shell that led to a server (`npm run dev` for the
/// `node` it started), with what's needed to stop and run it again.
public struct RestartSource: Sendable, Equatable {
    public var pid: Int32
    public var processGroup: Int32
    /// The shell it was typed in: never signalled.
    public var shellPID: Int32
    public var shellProcessGroup: Int32
    public var arguments: [String]
    public var folder: String
}

/// Finds listening servers with libproc (no `lsof`): this user's processes,
/// their TCP sockets in LISTEN, and each process's path, folder, command
/// line and parents. Running Servers, 2026-12-29.
public enum ServerScanner {
    /// One process, as the restart rule needs it.
    struct ProcessNode: Equatable {
        var pid: Int32
        var parent: Int32
        var group: Int32
        var name: String
    }

    static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "csh", "nu"]
    /// Tools whose listening ports are their own plumbing, not a server you
    /// started (Claude Code's IDE connection, …).
    static let quietNames: Set<String> = ["claude", "cursor-agent", "agy", "codex"]

    /// Servers of this user; `everything` keeps apps' and macOS's own ports.
    public static func scan(everything: Bool, excluding selfPID: Int32 = getpid()) -> [ListeningServer] {
        let uid = getuid()
        var servers: [ListeningServer] = []
        var nodes: [Int32: ProcessNode] = [:]
        for pid in allPIDs() where pid > 0 && pid != selfPID {
            guard let info = bsdInfo(pid), info.pbi_uid == uid else { continue }
            let sockets = listeningSockets(pid)
            guard !sockets.isEmpty else { continue }
            let path = executablePath(pid) ?? ""
            let name = processName(pid) ?? URL(fileURLWithPath: path).lastPathComponent
            guard everything || isDevServer(path: path, name: name) else { continue }
            var server = ListeningServer(
                pid: pid, started: Int(info.pbi_start_tvsec), name: name, path: path, folder: workingFolder(pid),
                ports: Array(Set(sockets.map(\.port))).sorted(), network: sockets.contains { $0.network })
            server.restart = restartSource(for: pid, nodes: &nodes)
            servers.append(server)
        }
        return servers.sorted { ($0.folder ?? $0.name, $0.pid) < ($1.folder ?? $1.name, $1.pid) }
    }

    /// Command-line programs only: not apps' own executables or helpers
    /// (anything inside an `.app`, except Postgres.app's `Contents/Versions`),
    /// not macOS's (`/System`, `/usr/libexec`, `/usr/sbin`, `/sbin`), not the
    /// tools in `quietNames`.
    static func isDevServer(path: String, name: String) -> Bool {
        if quietNames.contains(name.lowercased()) { return false }
        for prefix in ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"] where path.hasPrefix(prefix) { return false }
        if path.contains(".app/"), !path.contains(".app/Contents/Versions/") { return false }
        return true
    }

    // MARK: - Restart

    static func restartSource(for pid: Int32, nodes: inout [Int32: ProcessNode]) -> RestartSource? {
        var chain: [ProcessNode] = []
        var current = pid
        for _ in 0..<16 {
            guard current > 1, let node = nodes[current] ?? node(current) else { break }
            nodes[current] = node
            chain.append(node)
            current = node.parent
        }
        guard let index = sourceIndex(chain) else { return nil }
        let source = chain[index], shell = chain[index + 1]
        guard let arguments = arguments(source.pid), !arguments.isEmpty, let folder = workingFolder(source.pid) else { return nil }
        return RestartSource(pid: source.pid, processGroup: source.group, shellPID: shell.pid, shellProcessGroup: shell.group,
                             arguments: arguments, folder: folder)
    }

    /// `chain` runs from the server up to its oldest parent. The source is
    /// the child of the highest shell in it: for `node` ← `sh -c` ← `npm` ←
    /// `zsh` ← `login`, that's `npm` (`sh -c` is npm's, not yours). Nil when
    /// no shell started it (launchd's services: Stop only).
    static func sourceIndex(_ chain: [ProcessNode]) -> Int? {
        guard let shell = chain.indices.dropFirst().last(where: { shells.contains(baseName(chain[$0].name)) }) else { return nil }
        return shell - 1
    }

    /// "-zsh" (a login shell) → "zsh".
    static func baseName(_ name: String) -> String {
        name.hasPrefix("-") ? String(name.dropFirst()) : name
    }

    static func node(_ pid: Int32) -> ProcessNode? {
        guard let info = bsdInfo(pid) else { return nil }
        return ProcessNode(pid: pid, parent: Int32(info.pbi_ppid), group: Int32(info.pbi_pgid), name: processName(pid) ?? "")
    }

    // MARK: - libproc

    static func allPIDs() -> [Int32] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let found = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return Array(pids.prefix(max(0, Int(found))))
    }

    static func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func processName(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func workingFolder(_ pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    /// The command line (`KERN_PROCARGS2`: argc, the executable path, then argv).
    static func arguments(_ pid: Int32) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs(Array(buffer.prefix(size)))
    }

    static func parseProcArgs(_ data: [UInt8]) -> [String]? {
        guard data.count > 4 else { return nil }
        let argc = Int(data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard argc > 0, argc < 4096 else { return nil }
        var index = 4
        while index < data.count, data[index] != 0 { index += 1 }      // executable path
        while index < data.count, data[index] == 0 { index += 1 }      // padding
        var arguments: [String] = []
        while arguments.count < argc, index < data.count {
            let start = index
            while index < data.count, data[index] != 0 { index += 1 }
            arguments.append(String(decoding: data[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments.count == argc ? arguments : nil
    }

    struct Socket: Equatable {
        var port: UInt16
        var network: Bool
    }

    static func listeningSockets(_ pid: Int32) -> [Socket] {
        let bytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bytes) / stride + 16)
        let read = fds.withUnsafeMutableBytes { proc_pidinfo(pid, PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) }
        guard read > 0 else { return [] }
        var sockets: [Socket] = []
        for fd in fds.prefix(Int(read) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
            let ini = tcp.tcpsi_ini
            let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_lport))
            sockets.append(Socket(port: port, network: !isLoopback(ini)))
        }
        return sockets
    }

    static func isLoopback(_ ini: in_sockinfo) -> Bool {
        if ini.insi_vflag & UInt8(INI_IPV4) != 0 {
            let address = UInt32(bigEndian: ini.insi_laddr.ina_46.i46a_addr4.s_addr)
            return address >> 24 == 127
        }
        let bytes = withUnsafeBytes(of: ini.insi_laddr.ina_6) { Array($0) }
        return bytes.count == 16 && bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
    }
}
