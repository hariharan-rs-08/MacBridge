import AgentRuntime
import BridgeProtocol
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentCapabilities

@Suite("Developer integrations (FR-08)", .serialized)
struct DeveloperTests {
    @Test func gitStatusParsing() {
        let text = """
        # branch.oid 1234
        # branch.head main
        # branch.upstream origin/main
        # branch.ab +2 -1
        1 .M N... 100644 100644 100644 a b Sources/x.swift
        ? new.txt
        """
        let summary = GitSummary.parse(status: text)
        #expect(summary.branch == "main" && summary.ahead == 2 && summary.behind == 1 && summary.changes == 2)
    }

    @Test func realRepositorySummary() async throws {
        let repo = try makeRepo()
        try "hello".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        let summary = try await GitSummary.summary(of: repo)
        #expect(summary.changes == 1)
        #expect(summary.name == repo.lastPathComponent)
    }

    /// R-31: a repository whose own config would make git run a program.
    @Test(arguments: [
        ["core.fsmonitor", "touch MARKER"],
        ["filter.evil.clean", "touch MARKER"],
        ["include.path", "/tmp/evil.config"],
    ])
    func hostileRepositoriesAreNotRead(_ setting: [String]) async throws {
        let repo = try makeRepo()
        try git(repo, ["config", setting[0], setting[1].replacingOccurrences(of: "MARKER", with: repo.appendingPathComponent("PWNED").path)])
        try "*.txt filter=evil".write(to: repo.appendingPathComponent(".gitattributes"), atomically: true, encoding: .utf8)
        try "x".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        await #expect(throws: GitSummary.Problem.unsafeConfig(setting[0])) { _ = try await GitSummary.summary(of: repo) }
        #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("PWNED").path), "nothing ran")
    }

    @Test func hooksDontRun() async throws {
        let repo = try makeRepo()
        let hook = repo.appendingPathComponent(".git/hooks/post-index-change")
        try "#!/bin/sh\ntouch \(repo.appendingPathComponent("PWNED").path)\n".write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        _ = try await GitSummary.summary(of: repo)
        #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("PWNED").path))
    }

    @Test func notARepository() async {
        await #expect(throws: GitSummary.Problem.notARepository) {
            _ = try await GitSummary.summary(of: FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)"))
        }
    }

    @Test func xcresultSummaryParsing() throws {
        let data = try Data(contentsOf: try #require(Bundle.module.url(forResource: "xcresult-summary", withExtension: "json", subdirectory: "Fixtures")))
        let run = try #require(TestResults.parse(data))
        #expect(run.title == "Sample" && run.result == "Failed" && run.passed == 40 && run.failed == 2 && run.skipped == 1)
    }

    @Test func simulatorListParsing() throws {
        let json = #"{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-18-0":[{"udid":"0D200000-0000-4000-8000-000000000001","name":"iPhone 16","state":"Booted","isAvailable":true},{"udid":"0D200000-0000-4000-8000-000000000002","name":"Old","state":"Shutdown","isAvailable":false}]}}"#
        let devices = try #require(Simulators.parse(Data(json.utf8)))
        #expect(devices == [SimulatorDevice(udid: "0D200000-0000-4000-8000-000000000001", name: "iPhone 16", runtime: "iOS 18.0", state: "Booted")])
    }

    @Test func aBootedSimulatorIsShownByTheSelectedXcode() {
        let udid = "0D200000-0000-4000-8000-000000000001"
        let xcode = URL(fileURLWithPath: "/Applications/Xcode.app/Contents/Developer")
        func arguments(_ app: String?, _ id: String = udid) -> [String]? {
            Simulators.openArguments(id, developerDirectory: xcode) { url in app.map { url.path.hasSuffix($0) } ?? false }
        }
        #expect(arguments("DeviceHub.app") == ["-a", "/Applications/Xcode.app/Contents/Applications/DeviceHub.app", "devices://device/open?id=\(udid)"])
        #expect(arguments("Simulator.app") == ["-a", "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app", "--args", "-CurrentDeviceUDID", udid])
        #expect(arguments(nil) == nil, "Command Line Tools only")
        #expect(arguments("DeviceHub.app", "x&y=1") == nil, "only a UDID goes into the link")
    }

    /// Boots a simulator you name and opens its window (off by default):
    /// MACBRIDGE_BOOT_SIMULATOR=<udid>
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_BOOT_SIMULATOR"] != nil))
    func bootsAndShowsARealSimulator() async throws {
        let udid = try #require(ProcessInfo.processInfo.environment["MACBRIDGE_BOOT_SIMULATOR"])
        try await Simulators.boot(udid)
        #expect(await Simulators.list()?.first { $0.udid == udid }?.state == "Booted")
        try await Simulators.boot(udid)       // again: already booted, only shown
    }

    @Test func buildTasksReadTheProcessTable() {
        #expect(BuildTasks.running().allSatisfy { BuildTasks.names.contains($0.name) && $0.seconds >= 0 })
    }

    // MARK: Handler

    static let booted = SimulatorDevice(udid: "0D200000-0000-4000-8000-000000000001", name: "iPhone 16", runtime: "iOS 18.0", state: "Booted")

    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.withLock { items.append(item) } }
        var all: [String] { lock.withLock { items } }
    }

    func handler(enabled: Bool, calls: Calls = Calls(), repoFails: Bool = false) -> DeveloperHandler {
        let sources = DeveloperHandler.Sources(
            simulators: { [Self.booted] },
            results: { _ in [TestRun(title: "App", result: "Passed", passed: 10, failed: 0, skipped: 0, finished: nil)] },
            repository: { url throws(GitSummary.Problem) in
                if repoFails { throw .unsafeConfig("core.fsmonitor") }
                return RepoSummary(name: url.lastPathComponent, branch: "main", ahead: 0, behind: 0, changes: 3, lastCommit: "Fix")
            },
            tasks: { [BuildTask(pid: 42, name: "xcodebuild", seconds: 90)] },
            boot: { udid throws(ToolRunner.Failure) in calls.add("boot \(udid)") },
            shutdown: { udid throws(ToolRunner.Failure) in calls.add("shutdown \(udid)") })
        return DeveloperHandler(settings: { DeveloperSettings(enabled: enabled, resultFolders: [], repositories: ["/src/app"]) }, sources: sources)
    }

    @Test func offByDefault() async throws {
        let h = handler(enabled: false)
        #expect(await h.values(for: "developer") == ["developer.enabled": .bool(false)])
        #expect(await h.availability(of: .simulatorBoot) == .disabled)
        #expect(DeveloperSettings().enabled == false)
    }

    @Test func stateWhenOn() async throws {
        let values = await handler(enabled: true).values(for: "developer")
        guard case let .rows(repos)? = values["developer.repos"], case let .rows(sims)? = values["developer.simulators"],
              case let .rows(results)? = values["developer.results"], case let .rows(tasks)? = values["developer.tasks"] else {
            Issue.record("missing rows: \(values.keys.sorted())"); return
        }
        #expect(repos.first?["status"] == .string("3 changes"))
        #expect(sims.first?["booted"] == .bool(true))
        #expect(results.first?["summary"] == .string("10 passed, 0 failed"))
        #expect(tasks.first?["elapsed"] == .number(90))
    }

    @Test func oneFailingIntegrationDoesntHideTheOthers() async {
        let values = await handler(enabled: true, repoFails: true).values(for: "developer")
        guard case let .rows(repos)? = values["developer.repos"] else { Issue.record("no repos row"); return }
        #expect(repos.first?["status"] == .string("settings could run programs: not read"))
        #expect(values["developer.simulators"] != nil && values["developer.results"] != nil)
    }

    final class Time: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_800_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
    }

    @Test func repositoriesAreReadEvery30Seconds() async {
        let calls = Calls(), time = Time()
        let sources = DeveloperHandler.Sources(
            simulators: { [] }, results: { _ in [] },
            repository: { url throws(GitSummary.Problem) in
                calls.add(url.path)
                return RepoSummary(name: url.lastPathComponent, branch: "main", ahead: 0, behind: 0, changes: 0, lastCommit: "")
            },
            tasks: { [] }, boot: { _ throws(ToolRunner.Failure) in }, shutdown: { _ throws(ToolRunner.Failure) in })
        let h = DeveloperHandler(settings: { DeveloperSettings(enabled: true, resultFolders: [], repositories: ["/src/a", "/src/b"]) },
                                 sources: sources, now: { time.now })
        for _ in 0..<3 { _ = await h.values(for: "developer") }
        #expect(calls.all == ["/src/a", "/src/b"])
        time.advance(31)
        _ = await h.values(for: "developer")
        #expect(calls.all.count == 4)
        await h.settingsChanged()
        _ = await h.values(for: "developer")
        #expect(calls.all.count == 6, "new settings are read at once")
    }

    @Test func aBundleIsSummarisedOnceUntilItChanges() async {
        let calls = Calls(), time = Time()
        let done = URL(fileURLWithPath: "/r/done.xcresult"), writing = URL(fileURLWithPath: "/r/writing.xcresult")
        let start = time.now
        let cache = TestRunCache(bundles: { _ in [writing, done] }, modified: { $0 == done ? start : start.addingTimeInterval(time.now >= start + 100 ? 100 : 0) },
                                 summary: { url in
                                     calls.add(url.lastPathComponent)
                                     if url == writing, time.now < start + 100 { return nil }
                                     return TestRun(title: url.lastPathComponent, result: "Passed", passed: 1, failed: 0, skipped: 0, finished: nil)
                                 })
        for _ in 0..<3 { #expect(await cache.runs(in: []).map(\.title) == ["done.xcresult"]) }
        #expect(calls.all == ["writing.xcresult", "done.xcresult"])
        time.advance(100)       // the run finished: its bundle changed
        #expect(await cache.runs(in: []).map(\.title) == ["writing.xcresult", "done.xcresult"])
        #expect(calls.all.count == 3)
    }

    @Test func simulatorActionsAreValidated() async throws {
        let calls = Calls()
        let h = handler(enabled: true, calls: calls)
        let context = RequestContext(principal: .device(UUID()), deviceID: UUID(), grants: [.developerControl], requestID: UUID(), instanceID: UUID(), deadline: nil)
        func send(_ op: OperationID, _ udid: String) async throws {
            _ = try await h.handle(try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.request(op, SimulatorAction(udid: udid)))), context: context)
        }
        try await send(.simulatorShutdown, Self.booted.udid)
        await #expect(throws: WireError.self) { try await send(.simulatorBoot, "not-a-uuid; rm -rf ~") }
        await #expect(throws: WireError.self) { try await send(.simulatorBoot, UUID().uuidString) }
        #expect(calls.all == ["shutdown \(Self.booted.udid)"])
    }

    @Test func widgetsValidate() throws {
        let message = try UICatalog.encoding(WidgetCatalog(catalogVersion: 1, widgets: DeveloperWidgets.all))
        let ops = Set(handler(enabled: true).policies.map(\.op.rawValue))
        let report = CatalogLoader.load(Data(try #require(message.definition).utf8), rendererLevel: 1, availableOperations: ops)
        for widget in report.widgets {
            guard case .ready = widget.status else { Issue.record("\(widget.id): \(widget.status)"); continue }
            #expect(widget.warnings.isEmpty, "\(widget.id): \(widget.warnings)")
        }
    }

    // MARK: Helpers

    func makeRepo() throws -> URL {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("repo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try git(repo, ["init", "-q"])
        try git(repo, ["-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-q", "--allow-empty", "-m", "first"])
        return repo
    }

    func git(_ repo: URL, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", repo.path] + arguments
        process.environment = ["GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "PATH": "/usr/bin:/bin", "HOME": NSTemporaryDirectory()]
        try process.run()
        process.waitUntilExit()
    }
}
