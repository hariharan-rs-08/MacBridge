import AgentRuntime
import BridgeProtocol
import Foundation

/// The `antigravity` state topic (Antigravity widget): the quota `agy usage
/// --json` reports. agy is asked at most every 5 minutes (1 minute after a
/// problem), only while a device shows the card, and never while a device
/// waits: the answer comes from the last read and a new one runs in the
/// background (like Now Playing).
///
/// - `antigravity.status`: `ready`, `loading` (first read), `off` (agy not
///   installed), `signedOut`, `error`.
/// - `antigravity.message`: what to do, for `off`, `signedOut` and `error`.
/// - The most-used model group (the one closest to a limit; 2026-12-26):
///   `antigravity.group` ("Gemini models"); `antigravity.fiveHour`,
///   `antigravity.weekly` (percent used, like Claude's card, though agy
///   reports what's left) with `…Band`, `…Spoken`, `…Reset`
///   (`UsageLimit`); `antigravity.hasFiveHour` (Free and AI Plus plans
///   have only a weekly limit).
/// - The large card's groups, in agy's order (2026-12-30): `antigravity.g1.…`
///   and `antigravity.g2.…`, each with `shown`, `name` and the same limit keys.
/// - `antigravity.updated`: when the quota was read.
public final class AntigravityUsageState: StateProvider, @unchecked Sendable {
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let cli: AntigravityCLI
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    /// The last read and when; the last successful one is kept through a
    /// passing failure.
    private var last: (result: Result<AntigravityUsage, AntigravityProblem>, at: Date)?
    private var lastSuccess: (usage: AntigravityUsage, at: Date)?
    private var reading: Task<Void, Never>?

    static let interval: TimeInterval = 300
    static let retry: TimeInterval = 60

    public init(cli: AntigravityCLI = AntigravityCLI(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.cli = cli
        self.now = now
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        reading?.cancel()
        continuation.finish()
    }

    public var topics: [String: Set<PermissionID>] { ["antigravity": [.metricsRead]] }

    /// Reads again now (Settings › Antigravity after installing or signing in).
    public func refreshNow() {
        lock.withLock { last = last.map { ($0.result, .distantPast) } }
        startReadIfDue()
        continuation.yield()
    }

    /// Reads now and returns the result (Settings › Antigravity › Check Now);
    /// devices get it too.
    public func checkNow() async -> Result<AntigravityUsage, AntigravityProblem> {
        let result = await cli.usage()
        let finished = now()
        lock.withLock {
            last = (result, finished)
            if case let .success(usage) = result { lastSuccess = (usage, finished) }
        }
        continuation.yield()
        return result
    }

    /// The last read, for Settings.
    public var lastRead: (result: Result<AntigravityUsage, AntigravityProblem>, at: Date)? { lock.withLock { last } }

    public func values(for topic: String) async -> [String: StateItem] {
        guard topic == "antigravity" else { return [:] }
        startReadIfDue()
        let (last, success, isReading) = lock.withLock { (self.last, lastSuccess, reading != nil) }
        return Self.items(last: last, lastSuccess: success, reading: isReading, now: now())
    }

    private func startReadIfDue() {
        let current = now()
        let start = lock.withLock { () -> Bool in
            guard reading == nil else { return false }
            if let last {
                let wait = (try? last.result.get()) != nil ? Self.interval : Self.retry
                guard current.timeIntervalSince(last.at) >= wait else { return false }
            }
            reading = Task { [weak self] in
                guard let self else { return }
                let result = await cli.usage()
                let finished = now()
                lock.withLock {
                    last = (result, finished)
                    if case let .success(usage) = result { lastSuccess = (usage, finished) }
                    reading = nil
                }
                if case let .failure(problem) = result {
                    Log.antigravity.info("Antigravity quota not read: \(String(describing: problem), privacy: .public)")
                }
                continuation.yield()
            }
            return true
        }
        if start { Log.antigravity.debug("Reading the Antigravity quota in the background") }
    }

    // MARK: Values

    static func items(last: (result: Result<AntigravityUsage, AntigravityProblem>, at: Date)?,
                      lastSuccess: (usage: AntigravityUsage, at: Date)?, reading: Bool, now: Date) -> [String: StateItem] {
        func problem(_ status: String, _ message: String) -> [String: StateItem] {
            ["antigravity.status": .text(status), "antigravity.message": .text(message)]
        }
        switch last?.result {
        case nil:
            return problem("loading", String(localized: "Checking Antigravity…"))
        case .failure(.notInstalled)?:
            return problem("off", String(localized: "On your Mac, open MacBridge Settings › Antigravity and install the Antigravity CLI."))
        case .failure(.signedOut)?:
            return problem("signedOut", String(localized: "On your Mac, open MacBridge Settings › Antigravity and sign in."))
        case let .failure(.failed(message))? where lastSuccess == nil:
            return problem("error", message)
        default:
            guard let lastSuccess else { return problem("loading", String(localized: "Checking Antigravity…")) }
            guard let group = mostUsed(lastSuccess.usage.groups, now: now) else {
                return problem("error", String(localized: "Antigravity didn’t report a quota."))
            }
            var items: [String: StateItem] = [
                "antigravity.status": .text("ready"),
                "antigravity.message": .text(""),
                "antigravity.updated": .text(String(localized: "Updated \(ClaudeUsageState.updatedText(lastSuccess.at, now: now))")),
            ]
            items.merge(groupItems("antigravity", group, now: now)) { $1 }
            let shown = lastSuccess.usage.groups.filter { group in group.buckets.contains { $0.window == .fiveHour || $0.window == .weekly } }
            for slot in 1...2 {
                let prefix = "antigravity.g\(slot)"
                if shown.indices.contains(slot - 1) {
                    items.merge(groupItems(prefix, shown[slot - 1], now: now)) { $1 }
                    items["\(prefix).shown"] = .bool(true)
                } else {
                    items["\(prefix).shown"] = .bool(false)
                }
            }
            return items
        }
    }

    /// One group's name and limits under `prefix`.
    static func groupItems(_ prefix: String, _ group: AntigravityUsage.Group, now: Date) -> [String: StateItem] {
        var items: [String: StateItem] = [
            prefix == "antigravity" ? "antigravity.group" : "\(prefix).name": .text(displayName(group.name)),
            "\(prefix).hasFiveHour": .bool(false),
        ]
        for (key, window) in [("fiveHour", AntigravityUsage.Bucket.Window.fiveHour), ("weekly", .weekly)] {
            guard let bucket = group.buckets.first(where: { $0.window == window }) else { continue }
            if key == "fiveHour" { items["\(prefix).hasFiveHour"] = .bool(true) }
            let percent = used(bucket, now: now)
            items.merge(UsageLimit.items("\(prefix).\(key)", percent: percent, reset: bucket.resets.flatMap { $0 > now ? $0 : nil },
                                         weekly: window == .weekly, now: now)) { $1 }
        }
        return items
    }

    /// "Gemini Models" → "Gemini models".
    static func displayName(_ name: String) -> String {
        String(localized: "\(shortName(name)) models")
    }

    /// Percent used. A bucket past its reset time is unused again until agy
    /// says otherwise; one counted in units (no fraction) shows as unused.
    static func used(_ bucket: AntigravityUsage.Bucket, now: Date) -> Double {
        if let resets = bucket.resets, resets <= now { return 0 }
        return (1 - (bucket.remaining ?? 1)) * 100
    }

    /// The group closest to one of its limits; the first on a tie.
    static func mostUsed(_ groups: [AntigravityUsage.Group], now: Date) -> AntigravityUsage.Group? {
        func peak(_ group: AntigravityUsage.Group) -> Double {
            group.buckets.filter { $0.window == .fiveHour || $0.window == .weekly }.map { used($0, now: now) }.max() ?? -1
        }
        let shown = groups.filter { peak($0) >= 0 }
        return shown.reduce(nil) { best, group in best.map { peak(group) > peak($0) ? group : $0 } ?? group }
    }

    /// "Gemini Models" → "Gemini", for the title row.
    static func shortName(_ name: String) -> String {
        for suffix in [" models", " Models"] where name.hasSuffix(suffix) { return String(name.dropLast(suffix.count)) }
        return name
    }
}
