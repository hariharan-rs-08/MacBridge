import Foundation
import Testing
@testable import RendererModel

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
        report = CatalogLoader.load(try SampleCatalogs.v1, rendererLevel: 1, availableOperations: mediaOps)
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
        let data = try SampleCatalogs.v1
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
