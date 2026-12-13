import AgentCapabilities
import AgentCatalog
import AgentHost
import AgentMonitoring
import AgentRuntime
import AgentStore
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import CompanionHost
import CompanionRenderer
import CompanionStore
import Foundation
import Testing
@testable import CompanionSession

/// Phase 4 end to end (docs 4.10, FR-09).
@Suite("Dashboards end to end", .serialized)
@MainActor
struct DashboardFlowTests {
    func macApp(_ folder: URL) throws -> AgentController {
        let mac = AgentController(dependencies: AgentController.Dependencies(
            folder: folder, identityStore: InMemoryIdentityStore(), identityLabel: "agent",
            storeKey: InMemoryStoreKey(Data(repeating: 8, count: 32)), clock: SystemClock(),
            environment: StaticSessionEnvironment(), audit: InMemoryAuditSink(), agentName: "Studio Mac",
            agentVersion: "0.1.0", port: 0, advertise: false, addresses: { ["192.168.1.20"] }, hardwareUUID: { "HW" }))
        mac.register(MetricsHub(reader: SimulatedMetricReader()))
        mac.register(try CatalogHandler(widgets: MonitoringWidgets.all + ControlWidgets.all))
        mac.register(DashboardsHandler(folder: folder) {
            [WidgetCatalog.firstDashboard(monitoring: MonitoringWidgets.all, controls: ControlWidgets.all)]
        })
        return mac
    }

    func phone(_ identity: TestIdentities.Name, macs: InMemoryPairedMacStore, cache: CompanionCache) -> CompanionController {
        let identities = InMemoryIdentityStore(order: [identity])
        var deps = CompanionController.Dependencies(
            macs: macs,
            identity: { try identities.load(label: "d") ?? identities.create(label: "d", commonName: "T", preferSecureEnclave: true) },
            device: DeviceInfo(name: "Phone \(identity)", platform: "iOS", model: "iPhone18,2"),
            appVersion: "0.1.0", policy: Companion.fastPolicy, settings: Companion.fastSettings, discovery: false)
        deps.cache = cache
        return CompanionController(dependencies: deps)
    }

    func pair(_ phone: CompanionController, with mac: AgentController) async throws {
        let window = try #require(await mac.beginPairing())
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        phone.handleScannedPayloadForTesting(payload)
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        await mac.approve(mac.pendingApprovals[0].id)
        #expect(await eventually { await MainActor.run { phone.screen == .mac(.connected(.wifi)) } })
    }

    @Test func editsSyncLiveAndStaleSavesConflict() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dash-\(UUID().uuidString)")
        let mac = try macApp(folder)
        await mac.start()
        await mac.trustCurrentNetwork()
        let a = phone(.device, macs: InMemoryPairedMacStore(), cache: CompanionCache(folder: folder.appendingPathComponent("cacheA")))
        let b = phone(.stranger, macs: InMemoryPairedMacStore(), cache: CompanionCache(folder: folder.appendingPathComponent("cacheB")))
        try await pair(a, with: mac)
        try await pair(b, with: mac)

        #expect(await eventually { await MainActor.run { a.dashboards.selected?.pages.map(\.name) == ["Activity", "Controls"] } })
        #expect(await eventually { await MainActor.run { b.dashboards.selected != nil } })
        let stale = try #require(b.dashboards.selected)

        await a.dashboards.removeWidget(try #require(a.dashboards.page?.widgets.first?.id))
        #expect(await eventually { await MainActor.run { b.dashboards.page?.widgets.count == MonitoringWidgets.all.count - 1 } }, "B sees A's edit live")

        // B saves a copy based on the old revision: refused, nothing lost.
        var outdated = stale
        outdated.name = "From B"
        do {
            _ = try await b.session!.request(.dashboardsSave, outdated, as: DashboardSaved.self)
            Issue.record("a stale save was accepted")
        } catch {
            if case let .refused(wire) = error { #expect(wire.code == .storeConflict) } else { Issue.record("\(error)") }
        }

        // Pages and the dashboard list.
        await a.dashboards.addPage(named: "Desk")
        #expect(await eventually { await MainActor.run { b.dashboards.selected?.pages.count == 3 } })
        await a.dashboards.duplicateDashboard()
        #expect(await eventually { await MainActor.run { b.dashboards.dashboards.count == 2 } })
        await a.dashboards.deleteDashboard()
        #expect(await eventually { await MainActor.run { b.dashboards.dashboards.count == 1 } })

        await a.forgetMac()
        await b.forgetMac()
        await mac.shutDown()
    }

    @Test func dashboardsShowOfflineFromTheCache() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dash-\(UUID().uuidString)")
        let mac = try macApp(folder)
        await mac.start()
        await mac.trustCurrentNetwork()
        let macs = InMemoryPairedMacStore()
        let cache = CompanionCache(folder: folder.appendingPathComponent("cache"))
        let first = phone(.device, macs: macs, cache: cache)
        try await pair(first, with: mac)
        #expect(await eventually { await MainActor.run { first.dashboards.selected != nil && !first.widgets.widgets.isEmpty } })
        await mac.shutDown()

        // The app is opened again while the Mac is off.
        let again = phone(.device, macs: macs, cache: cache)
        await again.launch()
        #expect(again.dashboards.selected?.pages.first?.name == "Activity", "dashboards from the cache")
        #expect(again.widgets.widget(kind: "cpu.overview") != nil, "widgets from the cached catalog")
        #expect(again.screen != .mac(.connected(.wifi)))
    }

    @Test func importAndExport() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dash-\(UUID().uuidString)")
        let mac = try macApp(folder)
        await mac.start()
        await mac.trustCurrentNetwork()
        let a = phone(.device, macs: InMemoryPairedMacStore(), cache: CompanionCache(folder: folder.appendingPathComponent("cache")))
        try await pair(a, with: mac)
        #expect(await eventually { await MainActor.run { a.dashboards.selected != nil } })
        let file = try #require(a.dashboards.exportSelected())
        let text = String(decoding: file, as: UTF8.self)
        #expect(!text.contains("127.0.0.1") && !text.contains("pin"), "no addresses or keys in an export")
        #expect(await a.dashboards.importDashboard(file))
        #expect(await eventually { await MainActor.run { a.dashboards.dashboards.count == 2 } })
        #expect(await a.dashboards.importDashboard(Data("not json".utf8)) == false)
        #expect(a.dashboards.notice == "That file isn't a MacBridge dashboard.")
        await a.forgetMac()
        await mac.shutDown()
    }
}
