import Foundation
import Testing
@testable import BridgeProtocol

/// Level 7: the Mac says what a button means.
@Suite("Renderer level 7")
struct WidgetLevel7Tests {
    func buttons(level: Int) throws -> [ButtonNode] {
        let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("ui/catalog-level7.json")
        let report = CatalogLoader.load(try Data(contentsOf: url), rendererLevel: level)
        guard case let .ready(.list(list))? = report.widgets.first?.status else { return [] }
        return list.row.children.compactMap { if case let .button(button) = $0 { button } else { nil } }
    }

    @Test func roleProgressAndFailureText() throws {
        let buttons = try buttons(level: 7)
        #expect(buttons.count == 2)
        #expect(buttons[0].role == .destructive && buttons[0].progressLabel == "Quitting…")
        #expect(buttons[0].action.failureText == "Couldn’t quit {label}.")
        #expect(buttons[1].role == .standard, "an unknown role is an ordinary button")
        let again = try JSONDecoder().decode(ButtonNode.self, from: JSONEncoder().encode(buttons[0]))
        #expect(again == buttons[0])
    }

    @Test func tooLongTextsAreRefused() throws {
        let long = String(repeating: "x", count: 201)
        for button in [ButtonNode(label: "A", action: ActionRef(op: "a"), progressLabel: long), ButtonNode(label: "A", action: ActionRef(op: "a", failureText: long))] {
            let data = try JSONEncoder().encode(WidgetCatalog(catalogVersion: 1, widgets: [WidgetDefinition(id: "w", title: "W", root: .button(button))]))
            guard case .rejected? = CatalogLoader.load(data, rendererLevel: 7).widgets.first?.status else { Issue.record("accepted"); continue }
        }
    }
}
