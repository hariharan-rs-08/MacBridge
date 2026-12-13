import AgentCapabilities
import AgentCatalog
import AgentHost
import AgentRuntime
import AgentStore
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import CompanionHost
import CompanionRenderer
import Foundation
import Testing
@testable import CompanionSession

/// Phase 5 end to end (FR-08): developer status through StateHub, and a
/// simulator action, with fake tools behind the real handler.
@Suite("Developer dashboard end to end", .serialized)
@MainActor
struct DeveloperFlowTests {
    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ item: String) { lock.withLock { items.append(item) } }
        var all: [String] { lock.withLock { items } }
    }

    @Test func statusAndSimulatorActions() async throws {
        let calls = Calls()
        let udid = "0D200000-0000-4000-8000-000000000001"
        let sources = DeveloperHandler.Sources(
            simulators: { [SimulatorDevice(udid: udid, name: "iPhone 16", runtime: "iOS 18.0", state: "Booted")] },
            results: { _ in [TestRun(title: "App", result: "Failed", passed: 9, failed: 1, skipped: 0, finished: nil)] },
            repository: { url throws(GitSummary.Problem) in RepoSummary(name: url.lastPathComponent, branch: "main", ahead: 1, behind: 0, changes: 0, lastCommit: "x") },
            tasks: { [] },
            boot: { id throws(ToolRunner.Failure) in calls.add("boot \(id)") },
            shutdown: { id throws(ToolRunner.Failure) in calls.add("shutdown \(id)") })
        let developer = DeveloperHandler(settings: { DeveloperSettings(enabled: true, resultFolders: [], repositories: ["/src/app"]) }, sources: sources)
        let state = StateHub()
        await state.add(developer)

        let mac = AgentController(dependencies: AgentController.Dependencies(
            folder: FileManager.default.temporaryDirectory.appendingPathComponent("dev-\(UUID().uuidString)"),
            identityStore: InMemoryIdentityStore(), identityLabel: "agent",
            storeKey: InMemoryStoreKey(Data(repeating: 8, count: 32)), clock: SystemClock(),
            environment: StaticSessionEnvironment(), audit: InMemoryAuditSink(), agentName: "Studio Mac",
            agentVersion: "0.1.0", port: 0, advertise: false, addresses: { ["192.168.1.20"] }, hardwareUUID: { "HW" }))
        mac.register(developer)
        mac.register(state)
        mac.register(try CatalogHandler(widgets: DeveloperWidgets.all))
        await mac.start()
        await mac.trustCurrentNetwork()

        let identities = InMemoryIdentityStore(order: [.device])
        let phone = CompanionController(dependencies: CompanionController.Dependencies(
            macs: InMemoryPairedMacStore(),
            identity: { try identities.load(label: "d") ?? identities.create(label: "d", commonName: "T", preferSecureEnclave: true) },
            device: DeviceInfo(name: "Dev iPhone", platform: "iOS", model: "iPhone18,2"),
            appVersion: "0.1.0", policy: Companion.fastPolicy, settings: Companion.fastSettings, discovery: false).withTemporaryCache())
        let window = try #require(await mac.beginPairing())
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        phone.handleScannedPayloadForTesting(payload)
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        await mac.approve(mac.pendingApprovals[0].id)
        #expect(await eventually { await MainActor.run { phone.screen == .mac(.connected(.wifi)) } })

        // Without the grant: no developer state at all.
        #expect(phone.widgets.collection(for: "developer.simulators").isEmpty)

        let device = try #require(mac.devices.first?.id)
        await mac.setGrant(.developerStatusRead, true, for: device)
        await mac.setGrant(.developerControl, true, for: device)
        #expect(await eventually(8) { await MainActor.run {
            phone.widgets.collection(for: "developer.simulators").count == 1 && phone.widgets.isAvailable("developer.simulators.shutdown")
        } })
        #expect(phone.widgets.collection(for: "developer.results").first?["summary"] == .string("9 passed, 1 failed"))
        #expect(phone.widgets.collection(for: "developer.repos").first?["branch"] == .string("main"))

        let row = try #require(phone.widgets.collection(for: "developer.simulators").first)
        phone.widgets.perform(ActionRef(op: "developer.simulators.shutdown", params: ["udid": .string("$item.id")]), controlValue: nil, row: row)
        #expect(await eventually { calls.all == ["shutdown \(udid)"] })
        await phone.forgetMac()
        await mac.shutDown()
    }
}
