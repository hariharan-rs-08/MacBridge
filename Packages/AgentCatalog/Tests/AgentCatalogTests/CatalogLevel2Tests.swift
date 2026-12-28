import BridgeProtocol
import Foundation
import Testing
@testable import AgentCatalog

@Suite("Catalog: level-2 widget metadata")
struct CatalogLevel2Tests {
    static let full = WidgetDefinition(
        id: "disk.overview", title: "Disk",
        root: .value(ValueNode(label: "Available", bind: .metric("disk.available"), format: .bytes)),
        summary: "Space used and free", symbol: "internaldrive", sizes: [.small, .medium],
        layouts: [
            .small: .stack(StackNode(axis: .vertical, children: [
                .value(ValueNode(label: "Free", bind: .metric("disk.available.$config.volume"), format: .bytes,
                                 thresholds: [Threshold(below: 50e9, level: .warning, configKey: "warnBelow")])),
            ], when: ConfigCondition(key: "freeFirst", equals: .bool(true)))),
            .medium: .list(ListNode(label: "Volumes", bind: .collection("disk.list"), row: .value(ValueNode(bind: .item("label"), format: .number)),
                                    limit: 3, showsAll: true, pinned: RowMatch(field: "id", equalsState: "disk.current"))),
        ],
        options: [
            .picker("volume", "Disk", default: "boot", from: .state("disk.volumes")),
            .toggle("freeFirst", "Show free space first", default: false),
            .slider("warnBelow", "Warn when free space is under", default: 50e9, range: 10e9...200e9, step: 10e9, format: .bytes,
                    sentence: "Warn when free space is under {value}"),
        ])

    @Test func newFieldsRoundTrip() throws {
        let catalog = WidgetCatalog(catalogVersion: 7, widgets: [Self.full, sampleWidget])
        let decoded = try JSONDecoder().decode(WidgetCatalog.self, from: try JSONEncoder().encode(catalog))
        #expect(decoded == catalog)
        let widget = try #require(decoded.widgets.first)
        #expect(widget.summary == "Space used and free" && widget.symbol == "internaldrive")
        #expect(widget.offeredSizes == [.small, .medium] && widget.fitting(.large) == .medium)
        #expect(widget.layouts?["small"] != nil && widget.options?.count == 3)
        #expect(widget.resolvedConfiguration(["freeFirst": .bool(true)]) == ["volume": .string("boot"), "freeFirst": .bool(true), "warnBelow": .number(50e9)])
    }

    @Test func handlerServesTheNewFields() throws {
        let handler = try CatalogHandler(widgets: [Self.full])
        let report = CatalogLoader.load(Data(try #require(try UICatalog.encoding(handler.catalog).definition).utf8), rendererLevel: 2)
        let widget = try #require(report.widgets.first)
        #expect(widget.summary == "Space used and free" && widget.sizes == [.small, .medium] && widget.options.count == 3)
    }

    @Test func oldCatalogsWithoutTheNewFieldsStillDecode() throws {
        let json = #"""
        {"catalogVersion":3,"widgets":[{"id":"cpu.gauge","minRendererLevel":1,"title":"CPU",
         "root":{"type":"gauge","label":"CPU","bind":{"metric":"cpu.total"},"range":[0,100],"format":"percent"}}]}
        """#
        let catalog = try JSONDecoder().decode(WidgetCatalog.self, from: Data(json.utf8))
        let widget = try #require(catalog.widgets.first)
        #expect(widget.summary == nil && widget.symbol == nil && widget.sizes == nil && widget.layouts == nil && widget.options == nil)
        #expect(widget.offeredSizes == WidgetSize.allCases && widget.layout(for: .small) == widget.root)
        let report = CatalogLoader.load(Data(json.utf8), rendererLevel: 2)
        #expect(report.widgets.first?.sizes == WidgetSize.allCases)
    }

    @Test func firstDashboardUsesTheDesignSizes() {
        let small = WidgetDefinition(id: "network.overview", title: "Network", root: sampleWidget.root, sizes: [.small, .medium, .large])
        let mediumOnly = WidgetDefinition(id: "shortcuts.list", title: "Shortcuts", root: sampleWidget.root, sizes: [.medium])
        let dashboard = WidgetCatalog.firstDashboard(monitoring: [sampleWidget, small], controls: [mediumOnly])
        #expect(dashboard.pages[0].widgets.map(\.size) == [.medium, .small])
        #expect(dashboard.pages[1].widgets.map(\.size) == [.medium])   // small isn't offered: nearest is medium
    }
}
