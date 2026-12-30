import Foundation
import Testing
@testable import BridgeProtocol

/// Level 8 (design V15): row details, growing lists, columns, tones and
/// symbols inside a row's text.
@Suite("Renderer level 8")
struct WidgetLevel8Tests {
    static let row: UINode = .stack(StackNode(axis: .horizontal, children: [
        .value(ValueNode(bind: .item("label"), format: .number, tone: .item("nameTone"),
                         inline: InlineSymbol(bind: .item("scopeSymbol"), tone: .item("scopeTone"), trailing: true, spoken: .item("scopeSpoken")))),
        .badge(BadgeNode(bind: .item("battery"), inline: InlineSymbol(bind: .item("batterySymbol"), text: .item("batteryLow")))),
        .badge(BadgeNode(text: "Restarting…", busy: true)),
    ]))

    static func list(growLimit: Int = 4, columns: Int = 2) -> ListNode {
        ListNode(label: "Servers", bind: .collection("servers.list"), row: row, limit: 3, showsAll: true, growLimit: growLimit,
                 columns: columns,
                 details: RowDetails(groups: [DetailGroup(lines: [DetailLine(label: "Ports", field: "ports", noteField: "reachNote")])],
                                     actions: .button(ButtonNode(label: "Stop", action: ActionRef(op: "servers.stop"))), noteField: "note"),
                 spokenField: "spoken", footer: "Only servers started in Terminal can be restarted here.", groupField: "group")
    }

    func load(_ list: ListNode, level: Int = 8) throws -> WidgetStatus? {
        let widget = WidgetDefinition(id: "w", minRendererLevel: 8, title: "W", root: .list(list), fallback: .text(TextNode(text: "old")))
        let data = try JSONEncoder().encode(WidgetCatalog(catalogVersion: 1, widgets: [widget]))
        return CatalogLoader.load(data, rendererLevel: level).widgets.first?.status
    }

    @Test func roundTripsAndReadsItsFields() throws {
        let list = Self.list()
        let again = try JSONDecoder().decode(ListNode.self, from: JSONEncoder().encode(list))
        #expect(again == list)
        guard case let .ready(.list(loaded))? = try load(list) else { Issue.record("not ready"); return }
        #expect(loaded.details?.groups.first?.lines.first?.noteField == "reachNote")
        let bindings = UINode.list(list).allBindings
        #expect(bindings.contains(.item("scopeTone")) && bindings.contains(.item("batteryLow")) && bindings.contains(.item("nameTone")))
    }

    @Test func olderCompanionsDrawTheFallback() throws {
        guard case .fallback? = try load(Self.list(), level: 7) else { Issue.record("no fallback"); return }
    }

    @Test func limitsAreChecked() throws {
        guard case .rejected? = try load(Self.list(columns: 4)) else { Issue.record("4 columns accepted"); return }
        guard case .rejected? = try load(Self.list(growLimit: 0)) else { Issue.record("growLimit 0 accepted"); return }
    }

    @Test func toneWords() {
        #expect(Tone(rawValue: "secondary") == .secondary && Tone(rawValue: "loud") == nil)
    }
}
