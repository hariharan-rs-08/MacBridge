import AgentRuntime
import AgentStore
import BridgeProtocol
import Foundation
import Testing
@testable import AgentCatalog

let sampleWidget = WidgetDefinition(id: "cpu.gauge", title: "CPU",
                                    root: .gauge(GaugeNode(label: "CPU", bind: .metric("cpu.total"), range: [0, 100], format: .percent)))

@Test func moduleIsLinked() { #expect(AgentCatalogModule.name == "AgentCatalog") }

@Test func versionFollowsContent() throws {
    let a = try CatalogHandler(widgets: [sampleWidget])
    let b = try CatalogHandler(widgets: [sampleWidget])
    var changed = sampleWidget
    changed.title = "Processor"
    let c = try CatalogHandler(widgets: [changed])
    #expect(a.catalog.catalogVersion == b.catalog.catalogVersion)
    #expect(a.catalog.catalogVersion != c.catalog.catalogVersion)
    #expect(a.catalog.catalogVersion > 0)
}

@Test func cachedVersionGetsNoDefinition() async throws {
    let handler = try CatalogHandler(widgets: [sampleWidget])
    func ask(_ cached: Int?) async throws -> UICatalog {
        let frame = try BridgeJSON.encode(Envelope.request(.uiCatalog, UICatalogRequest(rendererLevel: 1, cachedVersion: cached)))
        let message = try OperationRegistry.v1.decode(frame)
        let context = RequestContext(principal: .localUser, deviceID: nil, grants: [], requestID: UUID(), instanceID: UUID(), deadline: nil)
        return try #require(try await handler.handle(message, context: context) as? UICatalog)
    }
    #expect(try await ask(nil).definition != nil)
    #expect(try await ask(handler.catalog.catalogVersion).definition == nil)
    #expect(try await ask(12345).definition != nil)
}

private func request<B: BridgeBody>(_ op: OperationID, _ body: B) throws -> IncomingMessage {
    try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.request(op, body)))
}

private let context = RequestContext(principal: .device(UUID()), deviceID: UUID(), grants: [], requestID: UUID(), instanceID: UUID(), deadline: nil)

@Suite("Dashboards (docs 4.10)")
struct DashboardsHandlerTests {
    func handler(_ folder: URL = FileManager.default.temporaryDirectory.appendingPathComponent("dash-\(UUID().uuidString)")) -> DashboardsHandler {
        DashboardsHandler(folder: folder) { [WidgetCatalog.firstDashboard(monitoring: [sampleWidget], controls: [])] }
    }

    @Test func firstRunCreatesADashboard() async {
        let list = await handler().all()
        #expect(list.count == 1 && list[0].pages[0].widgets.map(\.kind) == ["cpu.gauge"])
    }

    @Test func saveBumpsTheRevisionAndPersists() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dash-\(UUID().uuidString)")
        let h = handler(folder)
        var dashboard = await h.all()[0]
        dashboard.name = "Desk"
        let saved = try #require(try await h.handle(try request(.dashboardsSave, dashboard), context: context) as? DashboardSaved)
        #expect(saved.revision == dashboard.revision + 1)
        let reloaded = await handler(folder).all()
        #expect(reloaded[0].name == "Desk" && reloaded[0].revision == saved.revision)
    }

    @Test func aStaleRevisionIsAConflict() async throws {
        let h = handler()
        let original = await h.all()[0]
        var first = original
        first.name = "From the iPad"
        _ = try await h.handle(try request(.dashboardsSave, first), context: context)
        var second = original
        second.name = "From the iPhone"
        await #expect(throws: WireError.self) { _ = try await h.handle(try request(.dashboardsSave, second), context: context) }
        #expect(await h.all()[0].name == "From the iPad")
    }

    @Test func newDashboardsAndDelete() async throws {
        let h = handler()
        let extra = Dashboard(name: "Studio", pages: [DashboardPage(name: "One")])
        _ = try await h.handle(try request(.dashboardsSave, extra), context: context)
        #expect(await h.all().count == 2)
        let stored = try #require(await h.all().first { $0.id == extra.id })
        _ = try await h.handle(try request(.dashboardsDelete, DashboardDelete(id: stored.id, revision: stored.revision)), context: context)
        #expect(await h.all().count == 1)
    }

    @Test func invalidDashboardsAreRefused() async throws {
        let h = handler()
        let bad = Dashboard(name: "", pages: [])
        await #expect(throws: WireError.self) { _ = try await h.handle(try request(.dashboardsSave, bad), context: context) }
    }

    @Test func subscribersSeeEverySave() async throws {
        let h = handler()
        let stream = try await h.subscribe(try request(.dashboardsList, Empty()), context: context)
        var dashboard = try #require((stream.first as? DashboardList)?.dashboards.first)
        dashboard.pages[0].widgets.append(DashboardWidget(kind: "memory.overview", size: .small))
        _ = try await h.handle(try request(.dashboardsSave, dashboard), context: context)
        var iterator = stream.events.makeAsyncIterator()
        let update = try #require(await iterator.next() as? DashboardList)
        #expect(update.dashboards[0].pages[0].widgets.count == 2)
    }
}

/// Every released dashboards.json schema keeps loading (docs 4.10, 4.15).
@Suite("Dashboard schema fixtures")
struct DashboardFixtureTests {
    @Test func schema1Loads() async throws {
        let source = try #require(Bundle.module.url(forResource: "dashboards.v1", withExtension: "json", subdirectory: "Fixtures"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dfx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent("dashboards.json"))
        let list = await DashboardsHandler(folder: folder) { [] }.all()
        #expect(list.map(\.name) == ["Fixture"])
        #expect(list[0].pages[0].widgets.map(\.kind) == ["cpu.overview", "media.controls"])
        #expect(list[0].pages[0].widgets[1].size == .large)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_WRITE_FIXTURES"] == "1"))
    func writeSchema1() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let dashboard = Dashboard(id: UUID(uuidString: "0D100000-0000-4000-8000-000000000001")!, revision: 2, name: "Fixture", pages: [
            DashboardPage(id: UUID(uuidString: "0D100000-0000-4000-8000-000000000002")!, name: "Main", widgets: [
                DashboardWidget(id: UUID(uuidString: "0D100000-0000-4000-8000-000000000003")!, kind: "cpu.overview", size: .medium),
                DashboardWidget(id: UUID(uuidString: "0D100000-0000-4000-8000-000000000004")!, kind: "media.controls", size: .large,
                                configuration: ["title": .string("Music")]),
            ]),
        ])
        let store = VersionedStore<[Dashboard]>(name: "dashboards", folder: folder, schemaVersion: 1)
        try store.save([dashboard], revision: 1)
        try FileManager.default.moveItem(at: store.url, to: folder.appendingPathComponent("dashboards.v1.json"))
    }
}
