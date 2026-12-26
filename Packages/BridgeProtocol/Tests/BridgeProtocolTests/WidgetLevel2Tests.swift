import Foundation
import Testing
@testable import BridgeProtocol

@Suite("Renderer level 2 widget fields")
struct WidgetLevel2Tests {
    private let small = UINode.text(TextNode(text: "S"))
    private let medium = UINode.text(TextNode(text: "M"))

    private func catalog(_ widgets: [WidgetDefinition]) throws -> Data {
        try JSONEncoder().encode(WidgetCatalog(catalogVersion: 7, widgets: widgets))
    }

    @Test func levelOneCatalogStillDecodes() throws {
        let json = #"{"catalogVersion":1,"widgets":[{"id":"cpu.overview","minRendererLevel":1,"title":"CPU","root":{"type":"text","text":"x"}}]}"#
        let report = CatalogLoader.load(Data(json.utf8), rendererLevel: 2)
        let widget = try #require(report.widgets.first)
        #expect(widget.status == .ready(.text(TextNode(text: "x"))))
        #expect(widget.sizes == WidgetSize.allCases)
        #expect(widget.layouts.isEmpty)
        #expect(widget.options.isEmpty)
    }

    @Test func sizesLayoutsAndOptionsRoundTrip() throws {
        let definition = WidgetDefinition(
            id: "disk.overview", title: "Disk", root: medium, summary: "Space used and free", symbol: "internaldrive",
            sizes: [.small, .medium], layouts: [.small: small],
            options: [.toggle("freeFirst", "Show free space first", default: false),
                      .slider("warnBelow", "Warn", default: 50, range: 10...200, step: 10)])
        let report = CatalogLoader.load(try catalog([definition]), rendererLevel: 2)
        let widget = try #require(report.widgets.first)
        #expect(widget.summary == "Space used and free")
        #expect(widget.symbol == "internaldrive")
        #expect(widget.sizes == [.small, .medium])
        #expect(widget.node(for: .small) == small)
        #expect(widget.node(for: .medium) == medium)
        // Large isn't offered: the nearest offered size (medium) is drawn.
        #expect(widget.fitting(.large) == .medium)
        #expect(widget.node(for: .large) == medium)
        #expect(widget.options.map(\.key) == ["freeFirst", "warnBelow"])
    }

    @Test func levelOneRendererIgnoresLevelTwoFields() throws {
        let definition = WidgetDefinition(id: "w", title: "W", root: medium, sizes: [.small], layouts: [.small: small])
        let report = CatalogLoader.load(try catalog([definition]), rendererLevel: 1)
        let widget = try #require(report.widgets.first)
        #expect(widget.sizes == WidgetSize.allCases)
        #expect(widget.node(for: .small) == medium)
    }

    @Test func badLayoutIsDroppedNotFatal() throws {
        let tooWide = UINode.grid(GridNode(columns: 99, children: []))
        let definition = WidgetDefinition(id: "w", title: "W", root: medium, layouts: [.large: tooWide])
        let report = CatalogLoader.load(try catalog([definition]), rendererLevel: 2)
        let widget = try #require(report.widgets.first)
        #expect(widget.status == .ready(medium))
        #expect(widget.layouts[.large] == nil)
        #expect(widget.warnings.contains { $0.contains("layout large ignored") })
    }

    @Test func configurationDefaultsAndSubstitution() {
        let definition = WidgetDefinition(id: "w", title: "W", root: medium,
                                          options: [.picker("volume", "Disk", default: "boot"),
                                                    .slider("warnBelow", "Warn", default: 50, range: 10...200, step: 10)])
        let values = definition.resolvedConfiguration(["volume": .string("data")])
        #expect(values["volume"] == .string("data"))
        #expect(values["warnBelow"] == .number(50))
        #expect("disk.available.$config.volume".substitutingConfig(values) == "disk.available.data")
        #expect("under $config.warnBelow GB".substitutingConfig(values) == "under 50 GB")
    }

    @Test func belowThresholds() {
        let low = Threshold(below: 50, level: .warning, configKey: "warnBelow")
        #expect(low.matches(40))
        #expect(!low.matches(60))
        #expect(low.matches(60, bound: 100))
        #expect(Threshold(atLeast: 90, level: .critical).matches(95))
    }

    @Test func oldThresholdJSONDecodes() throws {
        let threshold = try JSONDecoder().decode(Threshold.self, from: Data(#"{"atLeast":70,"level":"warning"}"#.utf8))
        #expect(threshold.below == nil)
        #expect(threshold.matches(70))
    }
}
