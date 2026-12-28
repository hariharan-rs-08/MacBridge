import AgentRuntime
import BridgeProtocol
import Foundation

/// What the Mac user chose for the developer dashboard (feature flag off
/// by default, roadmap Phase 5).
public struct DeveloperSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// Folders holding `.xcresult` bundles (DerivedData by default).
    public var resultFolders: [String]
    public var repositories: [String]

    public init(enabled: Bool = false, resultFolders: [String] = [DeveloperSettings.derivedData], repositories: [String] = []) {
        self.enabled = enabled
        self.resultFolders = resultFolders
        self.repositories = repositories
    }

    public static var derivedData: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/DerivedData").path
    }
}

/// The developer dashboard's state (`developer` topic) and simulator
/// actions (FR-08). Each integration has its own timeout and reports its
/// own problem, so one failing never hides the others.
public actor DeveloperHandler: OperationHandler, StateProvider {
    public struct Sources: Sendable {
        public var simulators: @Sendable () async -> [SimulatorDevice]?
        public var results: @Sendable ([URL]) async -> [TestRun]
        public var repository: @Sendable (URL) async throws(GitSummary.Problem) -> RepoSummary
        public var tasks: @Sendable () -> [BuildTask]
        public var boot: @Sendable (String) async throws(ToolRunner.Failure) -> Void
        public var shutdown: @Sendable (String) async throws(ToolRunner.Failure) -> Void

        public init(simulators: @escaping @Sendable () async -> [SimulatorDevice]?, results: @escaping @Sendable ([URL]) async -> [TestRun],
                    repository: @escaping @Sendable (URL) async throws(GitSummary.Problem) -> RepoSummary, tasks: @escaping @Sendable () -> [BuildTask],
                    boot: @escaping @Sendable (String) async throws(ToolRunner.Failure) -> Void,
                    shutdown: @escaping @Sendable (String) async throws(ToolRunner.Failure) -> Void) {
            self.simulators = simulators
            self.results = results
            self.repository = repository
            self.tasks = tasks
            self.boot = boot
            self.shutdown = shutdown
        }

        /// The real tools.
        public static let system = Sources(
            simulators: { await Simulators.list() },
            results: { [cache = TestRunCache()] folders in await cache.runs(in: folders) },
            repository: { url throws(GitSummary.Problem) in try await GitSummary.summary(of: url) },
            tasks: { BuildTasks.running() },
            boot: { udid throws(ToolRunner.Failure) in try await Simulators.boot(udid) },
            shutdown: { udid throws(ToolRunner.Failure) in try await Simulators.shutdown(udid) })
    }

    private let settings: @Sendable () async -> DeveloperSettings
    private let sources: Sources
    public nonisolated let changes: AsyncStream<Void>
    private let changed: AsyncStream<Void>.Continuation
    /// Last problem logged per repository path, and whether simulators were
    /// unavailable: state refreshes often, so only changes are logged.
    private var repoProblems: [String: String] = [:]
    private var simulatorsUnavailable = false
    /// The last simulator list: the state is read again on every change of
    /// this topic and every 10 s, and `simctl` takes ~0.3 s.
    private var simulatorCache: (at: Date, list: [SimulatorDevice]?)?
    static let simulatorListAge: TimeInterval = 10
    /// The last summary of each repository (three `git` runs), by path.
    private var repoCache: [String: (at: Date, result: Result<RepoSummary, GitSummary.Problem>)] = [:]
    static let repositoryAge: TimeInterval = 30
    private let now: @Sendable () -> Date

    public init(settings: @escaping @Sendable () async -> DeveloperSettings, sources: Sources = .system,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.settings = settings
        self.sources = sources
        self.now = now
        (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    public nonisolated var topics: [String: Set<PermissionID>] { ["developer": [.developerStatusRead]] }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.simulatorBoot, kind: .command, permission: .developerControl, allowedWhileLocked: false,
                            apiTier: .documentedTool),
            OperationPolicy(.simulatorShutdown, kind: .command, permission: .developerControl, apiTier: .documentedTool),
        ]
    }

    public func availability(of op: OperationID) async -> Availability {
        await settings().enabled ? .available : .disabled
    }

    /// The Mac user changed the developer settings.
    public func settingsChanged() {
        Log.developer.info("Developer settings changed")
        repoCache = [:]
        simulatorCache = nil
        changed.yield()
    }

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        let op = request.header.op?.rawValue ?? "none"
        guard await settings().enabled else {
            Log.developer.info("\(op, privacy: .public) refused: the developer dashboard is off")
            throw WireError(code: .unsupported, message: "The developer dashboard is off on the Mac.")
        }
        guard let body = request.body(as: SimulatorAction.self), UUID(uuidString: body.udid) != nil else {
            Log.developer.info("\(op, privacy: .public) refused: not a simulator UDID")
            throw WireError(code: .invalidInput, message: "Unknown simulator.")
        }
        guard let devices = await sources.simulators(), devices.contains(where: { $0.udid == body.udid }) else {
            Log.developer.info("\(op, privacy: .public) refused: simulator \(body.udid, privacy: .public) isn't on this Mac")
            throw WireError(code: .invalidInput, message: "That simulator isn't on this Mac.")
        }
        let started = Date()
        do throws(ToolRunner.Failure) {
            if request.header.op == .simulatorBoot { try await sources.boot(body.udid) } else { try await sources.shutdown(body.udid) }
        } catch {
            Log.developer.error("\(op, privacy: .public) of \(body.udid, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            throw WireError(code: .failed, message: "The simulator didn't respond.")
        }
        Log.developer.info("\(op, privacy: .public) of \(body.udid, privacy: .public) ok in \(Date().timeIntervalSince(started), format: .fixed(precision: 3), privacy: .public) s")
        simulatorCache = nil
        changed.yield()
        return Empty()
    }

    private func repository(_ path: String) async -> Result<RepoSummary, GitSummary.Problem> {
        if let cached = repoCache[path], now().timeIntervalSince(cached.at) < Self.repositoryAge { return cached.result }
        let result: Result<RepoSummary, GitSummary.Problem>
        do throws(GitSummary.Problem) {
            result = .success(try await sources.repository(URL(fileURLWithPath: path)))
        } catch {
            result = .failure(error)
        }
        repoCache[path] = (now(), result)
        return result
    }

    public func values(for topic: String) async -> [String: StateItem] {
        let settings = await settings()
        guard settings.enabled else { return ["developer.enabled": .bool(false)] }
        var values: [String: StateItem] = ["developer.enabled": .bool(true)]

        let sources = self.sources
        let reuse = simulatorCache.map { now().timeIntervalSince($0.at) < Self.simulatorListAge } ?? false
        async let listed: [SimulatorDevice]? = reuse ? nil : sources.simulators()
        async let runs = sources.results(settings.resultFolders.map { URL(fileURLWithPath: $0) })
        let tasks = sources.tasks()

        var repos: [[String: ParamValue]] = []
        var problems: [String: String] = [:]
        for path in settings.repositories.prefix(20) {
            switch await repository(path) {
            case let .success(summary):
                repos.append(["id": .string(path), "label": .string(summary.name), "branch": .string(summary.branch),
                              "changes": .number(Double(summary.changes)), "ahead": .number(Double(summary.ahead)),
                              "behind": .number(Double(summary.behind)), "last": .string(summary.lastCommit),
                              "status": .string(summary.changes == 0 ? "No changes" : summary.changes == 1 ? "1 change" : "\(summary.changes) changes")])
            case let .failure(error):
                let reason = switch error {
                case .notARepository: "not a repository"
                case .unsafeConfig: "settings could run programs: not read"
                case .failed: "couldn't be read"
                }
                repos.append(["id": .string(path), "label": .string(URL(fileURLWithPath: path).lastPathComponent), "status": .string(reason)])
                problems[path] = reason
            }
        }
        values["developer.repos"] = .rows(repos)
        for (path, reason) in problems where repoProblems[path] != reason {
            Log.developer.error("Repository \(path) can't be summarised: \(reason, privacy: .public)")
        }
        for path in repoProblems.keys where problems[path] == nil {
            Log.developer.info("Repository \(path) no longer reports a problem")
        }
        repoProblems = problems

        let simulatorList: [SimulatorDevice]?
        if reuse {
            simulatorList = simulatorCache?.list
        } else {
            simulatorList = await listed
            simulatorCache = (now(), simulatorList)
        }
        if (simulatorList == nil) != simulatorsUnavailable {
            simulatorsUnavailable = simulatorList == nil
            if simulatorsUnavailable {
                Log.developer.error("Simulators unavailable (simctl failed; is Xcode installed?)")
            } else {
                Log.developer.info("Simulators available again")
            }
        }
        if let devices = simulatorList {
            values["developer.simulators"] = .rows(devices.prefix(30).map {
                ["id": .string($0.udid), "label": .string("\($0.name) · \($0.runtime)"), "name": .string($0.name),
                 "runtime": .string($0.runtime), "state": .string($0.state == "Shutdown" ? "Shut down" : $0.state),
                 "booted": .bool($0.state == "Booted"),
                 // One button per row: Start while shut down, Stop while running,
                 // none while booting or shutting down.
                 "canStart": .bool($0.state == "Shutdown"), "canStop": .bool($0.state == "Booted")]
            })
        } else {
            values["developer.simulators.problem"] = .text("Simulators unavailable (is Xcode installed?)")
        }
        let results = await runs
        values["developer.results"] = .rows(results.map(Self.resultRow))
        values["developer.failures"] = .rows(Self.failureRows(results))
        values["developer.tasks"] = .rows(tasks.map {
            ["id": .string("\($0.pid)"), "label": .string($0.name), "elapsed": .number(Double($0.seconds))]
        })
        return values
    }

    static func runID(_ run: TestRun) -> String { run.title + "\(Int(run.finished?.timeIntervalSince1970 ?? 0))" }

    /// A `developer.results` row: one test run.
    static func resultRow(_ run: TestRun) -> [String: ParamValue] {
        ["id": .string(runID(run)), "label": .string(run.title),
         "result": .string(run.result), "passed": .number(Double(run.passed)), "failed": .number(Double(run.failed)),
         "skipped": .number(Double(run.skipped)), "total": .number(Double(run.total)),
         "summary": .string("\(run.passed) passed, \(run.failed) failed"),
         "failedOfTotal": .string("\(run.failed) of \(run.total) failed")]
    }

    /// `developer.failures`: every failing test of the newest runs, newest
    /// run first, with the message the iPhone shows in Failed Tests.
    static func failureRows(_ runs: [TestRun]) -> [[String: ParamValue]] {
        Array(runs.flatMap { run in
            run.failures.enumerated().map { index, failure -> [String: ParamValue] in
                ["id": .string("\(runID(run))#\(index)"), "run": .string(runID(run)), "project": .string(run.title),
                 "label": .string(failure.name), "name": .string(failure.name), "message": .string(failure.message),
                 "target": .string(failure.target ?? "")]
            }
        }.prefix(50))
    }
}
