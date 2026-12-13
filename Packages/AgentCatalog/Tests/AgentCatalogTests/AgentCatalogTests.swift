import AgentRuntime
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
