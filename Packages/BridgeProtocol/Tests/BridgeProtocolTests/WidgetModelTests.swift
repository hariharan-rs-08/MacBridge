import Foundation
import Testing
@testable import BridgeProtocol

private func status(_ report: CatalogReport, _ id: String) -> WidgetStatus? {
    report.widgets.first { $0.id == id }?.status
}

private func isRejected(_ status: WidgetStatus?, containing text: String) -> Bool {
    if case let .rejected(reason) = status { return reason.contains(text) }
    return false
}

private let mediaOps: Set<String> = ["media.key", "audio.setVolume", "audio.setMute"]

@Suite("Sample catalog")
struct SampleCatalogTests {
    let report: CatalogReport

    init() throws {
        report = CatalogLoader.load(try UISamples.v1, rendererLevel: 1, availableOperations: mediaOps)
    }

    @Test func catalogDecodes() {
        #expect(report.catalogError == nil)
        #expect(report.catalogVersion == 1)
        #expect(report.widgets.count == 8)
    }

    @Test func goodWidgetsAreReady() {
        for id in ["cpu.gauge", "memory.usage", "network.throughput", "media.controls", "battery.summary"] {
            guard case .ready = status(report, id) else {
                Issue.record("\(id) is not ready: \(String(describing: status(report, id)))")
                continue
            }
        }
    }

    @Test func newerWidgetUsesFallback() {
        guard case let .fallback(node) = status(report, "future.heatmap") else {
            Issue.record("expected fallback"); return
        }
        #expect(node.typeName == "stack")
    }

    @Test func unknownPrimitiveIsAPlaceholderWithWarning() throws {
        let battery = try #require(report.widgets.first { $0.id == "battery.summary" })
        guard case let .ready(root) = battery.status else { Issue.record("not ready"); return }
        #expect(root.children.contains(.unknown(type: "ring3d")))
        #expect(battery.warnings.contains { $0.contains("ring3d") })
    }

    @Test func tooDeepIsRejected() {
        #expect(isRejected(status(report, "test.too-deep"), containing: "nested deeper than 8"))
    }

    @Test func malformedIsRejectedWithoutBreakingTheRest() {
        #expect(isRejected(status(report, "test.malformed"), containing: "bind"))
        #expect(report.widgets.filter { if case .ready = $0.status { true } else { false } }.count == 5)
    }

    @Test func noWarningsWhenAllOperationsAreOffered() throws {
        let media = try #require(report.widgets.first { $0.id == "media.controls" })
        #expect(media.warnings.isEmpty)
    }
}

@Suite("Limits and rules")
struct LimitTests {
    func catalog(_ root: String, minLevel: Int = 1, fallback: String? = nil) -> Data {
        let fb = fallback.map { ",\"fallback\":\($0)" } ?? ""
        return Data("""
        {"catalogVersion":1,"widgets":[{"id":"w","minRendererLevel":\(minLevel),"title":"W","root":\(root)\(fb)}]}
        """.utf8)
    }

    func firstStatus(_ data: Data, level: Int = 1, ops: Set<String>? = nil) -> WidgetStatus? {
        CatalogLoader.load(data, rendererLevel: level, availableOperations: ops).widgets.first?.status
    }

    @Test func nodeCountLimit() {
        let texts = Array(repeating: #"{"type":"text","text":"x"}"#, count: 500).joined(separator: ",")
        let root = #"{"type":"stack","axis":"vertical","children":[\#(texts)]}"#   // 501 nodes
        #expect(isRejected(firstStatus(catalog(root)), containing: "more than 500"))
    }

    @Test func stringLengthLimit() {
        let long = String(repeating: "a", count: 201)
        #expect(isRejected(firstStatus(catalog(#"{"type":"text","text":"\#(long)"}"#)), containing: "longer than 200"))
        let ok = String(repeating: "a", count: 200)
        guard case .ready = firstStatus(catalog(#"{"type":"text","text":"\#(ok)"}"#)) else {
            Issue.record("200 characters should be accepted"); return
        }
    }

    @Test func catalogSizeLimit() {
        let big = Data(count: 262_145)
        #expect(CatalogLoader.load(big, rendererLevel: 1).catalogError?.contains("limit 262144") == true)
    }

    @Test func rawNestingIsCheckedBeforeDecoding() {
        let hostile = Data((String(repeating: "[", count: 5000) + String(repeating: "]", count: 5000)).utf8)
        #expect(CatalogLoader.load(hostile, rendererLevel: 1).catalogError?.contains("nested 5000") == true)
    }

    @Test func rawNestingIgnoresBracketsInStrings() {
        #expect(CatalogLoader.rawNesting(Data(#"{"a":"[[[[{{{{"}"#.utf8)) == 1)
    }

    @Test func needsUpdateWithoutFallback() {
        #expect(firstStatus(catalog(#"{"type":"text","text":"x"}"#, minLevel: 3)) == .needsUpdate(minimumLevel: 3))
    }

    @Test func unavailableOperationIsAWarningNotAnError() throws {
        let root = #"{"type":"button","label":"Go","action":{"op":"apps.launch"}}"#
        let report = CatalogLoader.load(catalog(root), rendererLevel: 1, availableOperations: ["media.key"])
        let widget = try #require(report.widgets.first)
        guard case .ready = widget.status else { Issue.record("should still render"); return }
        #expect(widget.warnings.contains { $0.contains("apps.launch") })
    }

    @Test func invalidRangesAndColumnsAreRejected() {
        #expect(isRejected(firstStatus(catalog(#"{"type":"gauge","label":"g","bind":{"metric":"m"},"range":[5,5]}"#)), containing: "range"))
        #expect(isRejected(firstStatus(catalog(#"{"type":"grid","columns":9,"children":[]}"#)), containing: "columns"))
        #expect(isRejected(firstStatus(catalog(#"{"type":"button","label":"b","symbol":"../evil","action":{"op":"x"}}"#)), containing: "symbol"))
    }

    @Test func unknownEnumValuesFallBack() throws {
        let root = #"{"type":"value","bind":{"metric":"m"},"format":"lightYears"}"#
        guard case let .ready(.value(node)) = firstStatus(catalog(root)) else { Issue.record("not ready"); return }
        #expect(node.format == .number)
    }

    @Test func duplicateIDsAreRejected() {
        let widget = #"{"id":"w","minRendererLevel":1,"title":"W","root":{"type":"text","text":"x"}}"#
        let data = Data(#"{"catalogVersion":1,"widgets":[\#(widget),\#(widget)]}"#.utf8)
        let report = CatalogLoader.load(data, rendererLevel: 1)
        #expect(isRejected(report.widgets[1].status, containing: "duplicate"))
    }
}

@Suite("Wire format")
struct WireFormatTests {
    @Test func validWidgetsRoundTrip() throws {
        let data = try UISamples.v1
        struct Raw: Decodable { let widgets: [ReceivedCatalog.Lossy] }
        let definitions = try JSONDecoder().decode(Raw.self, from: data).widgets.compactMap { try? $0.result.get() }
        #expect(definitions.count == 7)   // all but the malformed one decode
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for definition in definitions where definition.id != "battery.summary" {   // unknown nodes keep only "type"
            let again = try JSONDecoder().decode(WidgetDefinition.self, from: encoder.encode(definition))
            #expect(again == definition, "\(definition.id) changed in a round trip")
        }
    }

    @Test func controlValueParameter() throws {
        let action = try JSONDecoder().decode(ActionRef.self, from: Data(#"{"op":"audio.setVolume","params":{"value":"$value","x":2,"y":true}}"#.utf8))
        #expect(action.params?["value"] == .controlValue)
        #expect(action.params?["x"] == .number(2))
        #expect(action.params?["y"] == .bool(true))
    }
}

enum UISamples {
    static var v1: Data {
        get throws {
            try Data(contentsOf: Bundle.module.url(forResource: "Fixtures", withExtension: nil)!
                .appendingPathComponent("ui/catalog-v1.json"))
        }
    }
}

@Suite("Level-1 additions (list, picker, progress, badge, symbol)")
struct LevelOneAdditionTests {
    func catalog(_ root: String) -> Data {
        Data(#"{"catalogVersion":1,"widgets":[{"id":"w","minRendererLevel":1,"title":"W","root":\#(root)}]}"#.utf8)
    }

    func firstStatus(_ root: String) -> WidgetStatus? {
        CatalogLoader.load(catalog(root), rendererLevel: 1).widgets.first?.status
    }

    @Test func listWithItemBindingsAndRowAction() throws {
        let root = #"{"type":"list","bind":{"collection":"process.top"},"limit":10,"row":{"type":"stack","axis":"horizontal","children":[{"type":"value","label":"CPU","bind":{"item":"cpu"},"format":"percent"},{"type":"button","label":"Quit","action":{"op":"processes.quit","params":{"pid":"$item.pid"}}}]}}"#
        guard case let .ready(.list(list)) = firstStatus(root) else { Issue.record("not ready: \(String(describing: firstStatus(root)))"); return }
        #expect(list.bind == .collection("process.top"))
        #expect(list.limit == 10)
        guard case let .stack(row) = list.row, case let .button(button) = row.children[1] else { Issue.record("row shape"); return }
        #expect(button.action.params?["pid"]?.itemField == "pid")
    }

    @Test func itemBindingsOutsideARowAreRejected() {
        #expect(isRejected(firstStatus(#"{"type":"value","bind":{"item":"cpu"},"format":"number"}"#), containing: "inside a list row"))
        #expect(isRejected(firstStatus(#"{"type":"button","label":"b","action":{"op":"x","params":{"p":"$item.id"}}}"#), containing: "inside a list row"))
    }

    @Test func listRules() {
        #expect(isRejected(firstStatus(#"{"type":"list","bind":{"state":"x"},"row":{"type":"text","text":"t"}}"#), containing: "collection"))
        #expect(isRejected(firstStatus(#"{"type":"list","bind":{"collection":"c"},"limit":500,"row":{"type":"text","text":"t"}}"#), containing: "limit"))
        let nested = #"{"type":"list","bind":{"collection":"c"},"row":{"type":"list","bind":{"collection":"d"},"row":{"type":"text","text":"t"}}}"#
        #expect(isRejected(firstStatus(nested), containing: "nested"))
    }

    @Test func pickerNeedsStateOptions() {
        let good = #"{"type":"picker","label":"Output","bind":{"state":"audio.output"},"options":{"state":"audio.outputs"},"action":{"op":"audio.setOutput","params":{"id":"$value"}}}"#
        guard case .ready(.picker) = firstStatus(good) else { Issue.record("picker not ready"); return }
        let bad = good.replacingOccurrences(of: #""options":{"state":"audio.outputs"}"#, with: #""options":{"metric":"m"}"#)
        #expect(isRejected(firstStatus(bad), containing: "options"))
    }

    @Test func progressBadgeSymbol() {
        guard case .ready(.progress) = firstStatus(#"{"type":"progress","label":"Battery","bind":{"metric":"battery.level"},"range":[0,100],"format":"percent"}"#) else {
            Issue.record("progress"); return
        }
        guard case .ready(.badge) = firstStatus(#"{"type":"badge","text":"Passed","level":"normal"}"#) else { Issue.record("badge"); return }
        #expect(isRejected(firstStatus(#"{"type":"badge"}"#), containing: "text or a binding"))
        guard case .ready(.symbol) = firstStatus(#"{"type":"symbol","name":"bolt.fill","label":"Charging"}"#) else { Issue.record("symbol"); return }
        #expect(isRejected(firstStatus(#"{"type":"symbol","name":"https://x","label":"x"}"#), containing: "symbol"))
    }

    @Test func fourteenPrimitives() {
        #expect(UINode.level1Types.count == 14)
    }

    @Test func catalogMessageRoundTrip() throws {
        let catalog = WidgetCatalog(catalogVersion: 4, widgets: [
            WidgetDefinition(id: "cpu.gauge", title: "CPU",
                             root: .gauge(GaugeNode(label: "CPU", bind: .metric("cpu.total"), range: [0, 100], format: .percent))),
        ])
        let message = try UICatalog.encoding(catalog)
        let report = CatalogLoader.load(Data(try #require(message.definition).utf8), rendererLevel: 1)
        #expect(report.catalogVersion == 4)
        guard case .ready(.gauge) = report.widgets.first?.status else { Issue.record("gauge not ready"); return }
    }

    @Test func framesNestedTooDeepAreRefused() {
        let deep = String(repeating: "[", count: 40) + String(repeating: "]", count: 40)
        let frame = Data(#"{"v":1,"id":"66666666-6666-4666-8666-666666666666","kind":"request","op":"ui.catalog","sentAt":"2026-12-13T10:00:00.000Z","body":{"rendererLevel":1,"x":\#(deep)}}"#.utf8)
        #expect(throws: ProtocolError.self) { try OperationRegistry.v1.decode(frame) }
    }
}

@Suite("Forward compatibility (thin companion)")
struct ForwardCompatibilityTests {
    @Test func responsesForUnknownOperationsKeepTheConnection() throws {
        let frame = Data(#"{"v":1,"id":"90000001-0000-4000-8000-000000000001","kind":"response","op":"future.action","re":"66666666-6666-4666-8666-666666666666","sentAt":"2026-12-13T10:00:00.000Z","body":{"ok":true}}"#.utf8)
        let message = try OperationRegistry.v1.decode(frame)
        #expect(message.header.op == "future.action" && message.body == nil)
    }

    @Test func eventsForUnknownOperationsAreSkipped() throws {
        let frame = Data(#"{"v":1,"id":"90000001-0000-4000-8000-000000000002","kind":"event","op":"future.stream","stream":"66666666-6666-4666-8666-666666666666","seq":1,"sentAt":"2026-12-13T10:00:00.000Z","body":{"x":1}}"#.utf8)
        #expect(try OperationRegistry.v1.decode(frame).body == nil)
    }

    @Test func actionParamsEncodeFlat() throws {
        struct SetVolume: Decodable { let value: Double; let device: String }
        let data = try JSONEncoder().encode(ActionParams(["value": .number(42), "device": .string("built-in")]))
        let typed = try JSONDecoder().decode(SetVolume.self, from: data)
        #expect(typed.value == 42 && typed.device == "built-in")
        #expect(try JSONDecoder().decode(ActionParams.self, from: data).values["value"] == .number(42))
    }
}

@Suite("Dashboards (docs 4.10)")
struct DashboardModelTests {
    let sample = Dashboard(name: "Home", pages: [DashboardPage(name: "Main", widgets: [DashboardWidget(kind: "cpu.overview")])])

    @Test func limits() {
        #expect(sample.problem == nil)
        var empty = sample
        empty.pages = []
        #expect(empty.problem != nil)
        var crowded = sample
        crowded.pages[0].widgets = Array(repeating: DashboardWidget(kind: "x"), count: 31)
        #expect(crowded.problem != nil)
    }

    @Test func exportImportGivesNewIDsAndNoRevision() throws {
        var saved = sample
        saved.revision = 7
        let data = try JSONEncoder().encode(DashboardExport(dashboard: saved))
        let imported = try #require(DashboardExport.importing(data))
        #expect(imported.id != saved.id && imported.revision == 0)
        #expect(imported.pages[0].widgets[0].kind == "cpu.overview")
        #expect(imported.pages[0].widgets[0].id != saved.pages[0].widgets[0].id)
        #expect(DashboardExport.importing(Data("{}".utf8)) == nil)
        #expect(DashboardExport.importing(Data(#"{"format":"other","version":1,"dashboard":{}}"#.utf8)) == nil)
    }

    @Test func unknownSizeFallsBack() throws {
        let widget = try JSONDecoder().decode(DashboardWidget.self, from: Data(#"{"id":"0D000000-0000-4000-8000-000000000003","kind":"k","size":"huge","configVersion":1,"configuration":{}}"#.utf8))
        #expect(widget.size == .medium)
    }
}
