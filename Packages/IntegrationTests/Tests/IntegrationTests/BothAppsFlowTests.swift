import AgentCatalog
import AgentHost
import AgentMonitoring
import AgentRuntime
import BridgeProtocol
import CompanionRenderer
import AgentStore
import BridgeCore
import BridgeSecurity
import BridgeTestSupport
import CompanionHost
import Foundation
import Testing
@testable import CompanionSession

/// Both apps' models against each other over TLS on loopback: what a user
/// does with the two screens, minus the screens.
@Suite("Both apps end to end", .serialized)
@MainActor
struct BothAppsFlowTests {
    func macApp() -> AgentController {
        AgentController(dependencies: AgentController.Dependencies(
            folder: FileManager.default.temporaryDirectory.appendingPathComponent("both-\(UUID().uuidString)"),
            identityStore: InMemoryIdentityStore(), identityLabel: "agent",
            storeKey: InMemoryStoreKey(Data(repeating: 8, count: 32)), clock: SystemClock(),
            environment: StaticSessionEnvironment(), audit: InMemoryAuditSink(), agentName: "Studio Mac",
            agentVersion: "0.1.0", port: 0, advertise: false, addresses: { ["192.168.1.20"] }, hardwareUUID: { "HW" }))
    }

    func phoneApp(_ macs: InMemoryPairedMacStore) -> CompanionController {
        let identities = InMemoryIdentityStore(order: [.device])
        return CompanionController(dependencies: CompanionController.Dependencies(
            macs: macs,
            identity: { try identities.load(label: "d") ?? identities.create(label: "d", commonName: "T", preferSecureEnclave: true) },
            device: DeviceInfo(name: "Hari's iPhone", platform: "iOS", model: "iPhone18,2"),
            appVersion: "0.1.0", policy: Companion.fastPolicy, settings: Companion.fastSettings, discovery: false).withTemporaryCache())
    }


    @Test func scanApproveUseRemove() async throws {
        let mac = macApp()
        await mac.start()
        await mac.trustCurrentNetwork()
        let macs = InMemoryPairedMacStore()
        let phone = phoneApp(macs)
        await phone.launch()
        #expect(phone.screen == .welcome)

        let window = try #require(await mac.beginPairing())
        // Loopback can't be in a real link (FR-02); feed the parsed link's loopback form.
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        phone.handleScannedPayloadForTesting(payload)
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        let approval = mac.pendingApprovals[0]
        #expect(approval.deviceName == "Hari's iPhone")
        #expect(await eventually { await MainActor.run {
            if case let .pairing(.awaitingApproval(name, code, _)) = phone.screen { name == "Studio Mac" && code == approval.comparisonCode } else { false }
        } })

        await mac.approve(approval.id)
        #expect(await eventually { await MainActor.run { phone.screen == .mac(.connected(.wifi)) } })
        #expect(try macs.all().count == 1, "credentials saved")
        #expect(phone.welcome?.agentName == "Studio Mac")

        // A restart of the phone app reconnects from the saved credentials.
        let relaunched = phoneApp(macs)
        await relaunched.launch()
        #expect(await eventually { await MainActor.run { relaunched.screen == .mac(.connected(.wifi)) } })

        // Removed on the Mac: both phone controllers see I8 and the credentials go.
        await mac.remove(mac.devices[0].id)
        #expect(await eventually { await MainActor.run { relaunched.screen == .mac(.removed) } })
        #expect(try macs.all().isEmpty)
        await relaunched.pairAgain()
        #expect(relaunched.screen == .welcome)
        await phone.forgetMac()
        await mac.shutDown()
    }

    @Test func rejectedOnTheMacShowsI4() async throws {
        let mac = macApp()
        await mac.start()
        await mac.trustCurrentNetwork()
        let phone = phoneApp(InMemoryPairedMacStore())
        let window = try #require(await mac.beginPairing())
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        phone.handleScannedPayloadForTesting(payload)
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        await mac.reject(mac.pendingApprovals[0].id)
        #expect(await eventually { await MainActor.run { phone.screen == .pairingProblem(.rejected) } })
        phone.dismissProblem()
        #expect(phone.screen == .welcome)
        await mac.shutDown()
    }

    @Test func theDashboardShowsTheMacsWidgetsWithLiveValues() async throws {
        let mac = macApp()
        mac.register(MetricsHub(reader: SimulatedMetricReader()))
        mac.register(try CatalogHandler(widgets: MonitoringWidgets.all))
        await mac.start()
        await mac.trustCurrentNetwork()
        let phone = phoneApp(InMemoryPairedMacStore())
        let window = try #require(await mac.beginPairing())
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        phone.handleScannedPayloadForTesting(payload)
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        await mac.approve(mac.pendingApprovals[0].id)
        #expect(await eventually { await MainActor.run { phone.screen == .mac(.connected(.wifi)) } })

        // The catalog comes from the Mac and passes the renderer's checks.
        #expect(await eventually { await MainActor.run { phone.widgets.widgets.count == 5 } })
        #expect(phone.widgets.widgets.map(\.id) == ["cpu.overview", "memory.overview", "network.overview", "disk.overview", "power.overview"])
        #expect(phone.widgets.widgets.allSatisfy { if case .ready = $0.status { true } else { false } })
        // Values stream in: the first answer, then samples every 2 s.
        #expect(await eventually(8) { await MainActor.run { (phone.widgets.sample(for: "cpu.total")?.history.count ?? 0) >= 2 } })
        #expect(phone.widgets.sample(for: "memory.used")?.value == Double(8 << 30))
        #expect(phone.widgets.isStale() == false)
        await phone.forgetMac()
        await mac.shutDown()
    }

    @Test func aNewerIPhoneAppIsToldToUpdateTheMac() async throws {
        let mac = macApp()
        await mac.start()
        await mac.trustCurrentNetwork()
        let identities = InMemoryIdentityStore(order: [.device])
        var deps = CompanionController.Dependencies(
            macs: InMemoryPairedMacStore(),
            identity: { try identities.load(label: "d") ?? identities.create(label: "d", commonName: "T", preferSecureEnclave: true) },
            device: DeviceInfo(name: "Future iPhone", platform: "iOS", model: "iPhone99,1"),
            appVersion: "9.0", policy: Companion.fastPolicy, settings: Companion.fastSettings, discovery: false).withTemporaryCache()
        deps.protocolVersions = VersionRange(5...7)
        let phone = CompanionController(dependencies: deps)
        let window = try #require(await mac.beginPairing())
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        phone.handleScannedPayloadForTesting(payload)
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        await mac.approve(mac.pendingApprovals[0].id)
        let reached = await eventually { await MainActor.run { phone.screen == .mac(.updateNeeded(.updateMac)) } }
        #expect(reached)
        #expect(phone.macVersion == "0.1.0")
        await mac.shutDown()
    }
}
