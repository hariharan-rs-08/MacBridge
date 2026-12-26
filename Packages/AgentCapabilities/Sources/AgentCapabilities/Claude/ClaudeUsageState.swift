import AgentRuntime
import BridgeProtocol
import Foundation

/// One Claude Code session's newest status-line input (the fields the
/// Claude widget uses; code.claude.com/docs/en/statusline).
struct ClaudeSessionInput: Decodable, Sendable {
    struct Model: Decodable, Sendable { var id: String?; var displayName: String? }
    struct Workspace: Decodable, Sendable { var currentDir: String?; var projectDir: String? }
    struct Cost: Decodable, Sendable {
        var totalCostUsd: Double?
        var totalLinesAdded: Int?
        var totalLinesRemoved: Int?
    }
    struct ContextWindow: Decodable, Sendable { var usedPercentage: Double? }
    struct Window: Decodable, Sendable { var usedPercentage: Double?; var resetsAt: Double? }
    struct RateLimits: Decodable, Sendable { var fiveHour: Window?; var sevenDay: Window? }

    var sessionId: String?
    var sessionName: String?
    var model: Model?
    var workspace: Workspace?
    var cwd: String?
    var cost: Cost?
    var contextWindow: ContextWindow?
    var rateLimits: RateLimits?
}

/// A session file and when Claude Code last wrote it.
struct ClaudeSession: Sendable {
    var input: ClaudeSessionInput
    var updated: Date
}

/// The `claude` state topic (Claude widget): the plan's usage limits and
/// today's Claude Code work, from the sessions `ClaudeCodeLink` keeps.
///
/// - `claude.status`: `off` (not connected), `waiting` (connected, no
///   usage limits yet: they come with the first reply on a Pro, Max or
///   Ultra plan) or `ready`.
/// - `claude.fiveHour`, `claude.weekly`: percent used; `…Band` the level
///   (`normal` under 75%, `warning` under 90%, else `critical`); `…Reset`
///   when the window starts again.
/// - `claude.updated`: when Claude Code last reported (the limits also
///   count use of Claude on the web and in the apps, which shows only at
///   Claude Code's next reply).
/// - `claude.todayCost`, `claude.todaySummary`: today's sessions.
/// - `claude.sessions`: sessions active in the last 10 minutes (rows
///   `id`, `project`, `detail`, `cost`).
public final class ClaudeUsageState: StateProvider, @unchecked Sendable {
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let link: ClaudeCodeLink
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var watcher: DispatchSourceFileSystemObject?
    private let queue = DispatchQueue(label: "com.macbridge.claude")

    /// Session files older than this are deleted.
    static let keep: TimeInterval = 8 * 24 * 3600
    /// A session counts as active this long after its last reply.
    static let active: TimeInterval = 10 * 60

    public init(link: ClaudeCodeLink = ClaudeCodeLink(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.link = link
        self.now = now
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        watcher?.cancel()
        continuation.finish()
    }

    public var topics: [String: Set<PermissionID>] { ["claude": [.metricsRead]] }

    /// Call after connecting or disconnecting: devices update at once.
    public func linkChanged() {
        lock.withLock {
            watcher?.cancel()
            watcher = nil
        }
        continuation.yield()
    }

    public func values(for topic: String) async -> [String: StateItem] {
        guard topic == "claude" else { return [:] }
        let status = link.status
        let sessions = status == .connected ? loadSessions() : []
        if status == .connected { watchSessions() }
        return Self.items(connected: status == .connected, sessions: sessions, now: now())
    }

    // MARK: Reading

    private func loadSessions() -> [ClaudeSession] {
        let files = FileManager.default
        let folder = link.sessionsFolder
        guard let urls = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                        options: [.skipsHiddenFiles]) else { return [] }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let current = now()
        var sessions: [ClaudeSession] = []
        for url in urls where url.pathExtension == "json" {
            let updated = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if current.timeIntervalSince(updated) > Self.keep {
                try? files.removeItem(at: url)
                continue
            }
            guard let data = try? Data(contentsOf: url), data.count < 1_000_000,
                  let input = try? decoder.decode(ClaudeSessionInput.self, from: data) else { continue }
            sessions.append(ClaudeSession(input: input, updated: updated))
        }
        return sessions
    }

    /// Publishes as soon as Claude Code writes a session (else within the
    /// state hub's 10 s refresh).
    private func watchSessions() {
        lock.withLock {
            guard watcher == nil else { return }
            let descriptor = open(link.sessionsFolder.path, O_EVTONLY)
            guard descriptor >= 0 else { return }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: queue)
            source.setEventHandler { [continuation] in continuation.yield() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watcher = source
            Log.claude.info("Watching Claude Code sessions for the Claude widget")
        }
    }

    // MARK: Values

    static func items(connected: Bool, sessions: [ClaudeSession], now: Date) -> [String: StateItem] {
        guard connected else {
            return ["claude.status": .text("off"), "claude.sessions": .rows([])]
        }
        let newest = sessions.sorted { $0.updated > $1.updated }
        var items: [String: StateItem] = [:]
        // The limits are the account's: the newest session that reported them.
        if let limited = newest.first(where: { $0.input.rateLimits?.fiveHour != nil || $0.input.rateLimits?.sevenDay != nil }) {
            items["claude.status"] = .text("ready")
            items["claude.updated"] = .text(String(localized: "Updated \(updatedText(limited.updated, now: now))"))
            for (key, window, isWeekly) in [("fiveHour", limited.input.rateLimits?.fiveHour, false),
                                             ("weekly", limited.input.rateLimits?.sevenDay, true)] {
                let (percent, reset) = windowState(window, now: now, weekly: isWeekly)
                items["claude.\(key)"] = .number(percent)
                items["claude.\(key)Band"] = .text(band(percent))
                items["claude.\(key)Reset"] = .text(reset)
            }
        } else {
            items["claude.status"] = .text("waiting")
        }
        let calendar = Calendar.current
        let today = newest.filter { calendar.isDate($0.updated, inSameDayAs: now) }
        let cost = today.reduce(0) { $0 + ($1.input.cost?.totalCostUsd ?? 0) }
        let added = today.reduce(0) { $0 + ($1.input.cost?.totalLinesAdded ?? 0) }
        let removed = today.reduce(0) { $0 + ($1.input.cost?.totalLinesRemoved ?? 0) }
        items["claude.todayCost"] = .text(money(cost))
        items["claude.todaySessions"] = .number(Double(today.count))
        items["claude.todaySummary"] = .text(today.isEmpty
            ? String(localized: "No sessions today")
            : String(localized: "\(today.count) sessions · +\(added.formatted()) −\(removed.formatted()) lines"))
        items["claude.sessions"] = .rows(newest.filter { now.timeIntervalSince($0.updated) <= active }.map { row($0) })
        return items
    }

    /// Percent used and when the window starts again. A window whose reset
    /// time has passed is empty until the next reply reports it.
    static func windowState(_ window: ClaudeSessionInput.Window?, now: Date, weekly: Bool) -> (Double, String) {
        guard let window, let resets = window.resetsAt.map(Date.init(timeIntervalSince1970:)), resets > now else {
            return (0, String(localized: "Not used since it reset"))
        }
        let percent = min(100, max(0, window.usedPercentage ?? 0))
        let style: Date.FormatStyle = weekly || !Calendar.current.isDate(resets, inSameDayAs: now)
            ? .dateTime.weekday(.abbreviated).hour().minute()
            : .dateTime.hour().minute()
        return (percent, String(localized: "Resets \(resets.formatted(style))"))
    }

    static func band(_ percent: Double) -> String {
        percent >= 90 ? "critical" : percent >= 75 ? "warning" : "normal"
    }

    static func updatedText(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return String(localized: "just now") }
        let style: Date.FormatStyle = Calendar.current.isDate(date, inSameDayAs: now)
            ? .dateTime.hour().minute()
            : .dateTime.weekday(.abbreviated).hour().minute()
        return date.formatted(style)
    }

    static func money(_ dollars: Double) -> String {
        dollars.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    static func row(_ session: ClaudeSession) -> [String: ParamValue] {
        let input = session.input
        let folder = input.workspace?.projectDir ?? input.workspace?.currentDir ?? input.cwd
        let project = folder.map { ($0 as NSString).lastPathComponent } ?? input.sessionName ?? String(localized: "Session")
        var detail: [String] = []
        if let model = input.model?.displayName ?? input.model?.id { detail.append(model) }
        if let context = input.contextWindow?.usedPercentage {
            detail.append(String(localized: "Context \(Int(context.rounded()))%"))
        }
        return [
            "id": .string(input.sessionId ?? project),
            "project": .string(project),
            "detail": .string(detail.joined(separator: " · ")),
            "cost": .string(money(input.cost?.totalCostUsd ?? 0)),
        ]
    }
}
