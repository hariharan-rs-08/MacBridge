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
            results: { folders in
                var runs: [TestRun] = []
                for bundle in TestResults.newestBundles(in: folders) {
                    if let run = await TestResults.summary(of: bundle) { runs.append(run) }
                }
                return runs
            },
            repository: { url throws(GitSummary.Problem) in try await GitSummary.summary(of: url) },
            tasks: { BuildTasks.running() },
            boot: { udid throws(ToolRunner.Failure) in try await Simulators.boot(udid) },
            shutdown: { udid throws(ToolRunner.Failure) in try await Simulators.shutdown(udid) })
    }

    private let settings: @Sendable () async -> DeveloperSettings
    private let sources: Sources
    public nonisolated let changes: AsyncStream<Void>
    private let changed: AsyncStream<Void>.Continuation

    public init(settings: @escaping @Sendable () async -> DeveloperSettings, sources: Sources = .system) {
        self.settings = settings
        self.sources = sources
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
    public func settingsChanged() { changed.yield() }

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        guard await settings().enabled else { throw WireError(code: .unsupported, message: "The developer dashboard is off on the Mac.") }
        guard let body = request.body(as: SimulatorAction.self), UUID(uuidString: body.udid) != nil else {
            throw WireError(code: .invalidInput, message: "Unknown simulator.")
        }
        guard let devices = await sources.simulators(), devices.contains(where: { $0.udid == body.udid }) else {
            throw WireError(code: .invalidInput, message: "That simulator isn't on this Mac.")
        }
        do throws(ToolRunner.Failure) {
            if request.header.op == .simulatorBoot { try await sources.boot(body.udid) } else { try await sources.shutdown(body.udid) }
        } catch {
            throw WireError(code: .failed, message: "The simulator didn't respond.")
        }
        changed.yield()
        return Empty()
    }

    public func values(for topic: String) async -> [String: StateItem] {
        let settings = await settings()
        guard settings.enabled else { return ["developer.enabled": .bool(false)] }
        var values: [String: StateItem] = ["developer.enabled": .bool(true)]

        let sources = self.sources
        async let simulators = sources.simulators()
        async let runs = sources.results(settings.resultFolders.map { URL(fileURLWithPath: $0) })
        let tasks = sources.tasks()

        var repos: [[String: ParamValue]] = []
        for path in settings.repositories.prefix(20) {
            let url = URL(fileURLWithPath: path)
            do throws(GitSummary.Problem) {
                let summary = try await sources.repository(url)
                repos.append(["id": .string(path), "label": .string(summary.name), "branch": .string(summary.branch),
                              "changes": .number(Double(summary.changes)), "ahead": .number(Double(summary.ahead)),
                              "behind": .number(Double(summary.behind)), "last": .string(summary.lastCommit),
                              "status": .string(summary.changes == 0 ? "clean" : "\(summary.changes) changed")])
            } catch {
                let reason = switch error {
                case .notARepository: "not a repository"
                case .unsafeConfig: "settings could run programs: not read"
                case .failed: "couldn't be read"
                }
                repos.append(["id": .string(path), "label": .string(url.lastPathComponent), "status": .string(reason)])
            }
        }
        values["developer.repos"] = .rows(repos)

        if let devices = await simulators {
            values["developer.simulators"] = .rows(devices.prefix(30).map {
                ["id": .string($0.udid), "label": .string("\($0.name) · \($0.runtime)"), "state": .string($0.state),
                 "booted": .bool($0.state == "Booted")]
            })
        } else {
            values["developer.simulators.problem"] = .text("Simulators unavailable (is Xcode installed?)")
        }
        values["developer.results"] = .rows(await runs.map { run in
            ["id": .string(run.title + "\(run.finished?.timeIntervalSince1970 ?? 0)"), "label": .string(run.title),
             "result": .string(run.result), "passed": .number(Double(run.passed)), "failed": .number(Double(run.failed)),
             "summary": .string("\(run.passed) passed, \(run.failed) failed")]
        })
        values["developer.tasks"] = .rows(tasks.map {
            ["id": .string("\($0.pid)"), "label": .string($0.name), "elapsed": .number(Double($0.seconds))]
        })
        return values
    }
}
