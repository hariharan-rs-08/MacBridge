import Foundation
import Testing
@testable import BridgeProtocol

/// Level 9 (the AI usage cards, 2026-12-30): a bar's caption and spoken
/// words, grids that drop columns when narrow, small symbols.
@Suite("Renderer level 9")
struct WidgetLevel9Tests {
    static func card(minColumnWidth: Double? = 270) -> UINode {
        .grid(GridNode(columns: 2, children: [
            .symbol(SymbolNode(name: "clock", label: "5-hour limit", small: true)),
            .progress(ProgressNode(label: "5-hour limit used", bind: .state("claude.fiveHour"), range: [0, 100], format: .percent,
                                   levelBind: .state("claude.fiveHourBand"), caption: "used", spoken: .state("claude.fiveHourSpoken"))),
        ], minColumnWidth: minColumnWidth))
    }

    func load(_ root: UINode, level: Int = 9) throws -> WidgetStatus? {
        let widget = WidgetDefinition(id: "w", minRendererLevel: 9, title: "W", root: root, fallback: .text(TextNode(text: "old")))
        let data = try JSONEncoder().encode(WidgetCatalog(catalogVersion: 1, widgets: [widget]))
        return CatalogLoader.load(data, rendererLevel: level).widgets.first?.status
    }

    @Test func roundTripsAndReadsItsFields() throws {
        let card = Self.card()
        #expect(try JSONDecoder().decode(UINode.self, from: JSONEncoder().encode(card)) == card)
        guard case .ready? = try load(card) else { Issue.record("not ready"); return }
        #expect(card.allBindings.contains(.state("claude.fiveHourSpoken")))
    }

    @Test func olderCompanionsDrawTheFallback() throws {
        guard case .fallback? = try load(Self.card(), level: 8) else { Issue.record("no fallback"); return }
    }

    @Test func columnWidthIsChecked() throws {
        guard case .rejected? = try load(Self.card(minColumnWidth: 10)) else { Issue.record("10 pt columns accepted"); return }
    }
}
