import BridgeProtocol
import Foundation
import Testing
@testable import CompanionRenderer

// Renderer level 2: options applied to nodes, lists with a pinned row, and
// thresholds read from options.

@Test func configIsSubstitutedEverywhere() {
    let node = UINode.stack(StackNode(axis: .vertical, children: [
        .text(TextNode(text: "Volume $config.volume")),
        .value(ValueNode(label: "Free on $config.volume", bind: .state("disk.$config.volume.free"), format: .bytes)),
        .gauge(GaugeNode(label: "G", bind: .metric("cpu.core.$config.core"), range: [0, 100])),
        .list(ListNode(label: "Rows", bind: .collection("items.$config.volume"),
                       row: .button(ButtonNode(label: "Open", action: ActionRef(op: "apps.launch", params: [
                           "id": .string("$item.id"), "where": .string("on $config.volume"), "limit": .string("$config.limit"),
                       ])))),
              ),
    ]))
    let applied = node.applyingConfig(["volume": .string("Data"), "core": .number(3), "limit": .number(50)])
    guard case let .stack(stack) = applied, stack.children.count == 4 else { Issue.record("not a stack of 4"); return }
    #expect(stack.children[0] == .text(TextNode(text: "Volume Data")))
    if case let .value(value) = stack.children[1] {
        #expect(value.label == "Free on Data")
        #expect(value.bind == .state("disk.Data.free"))
    } else { Issue.record("value missing") }
    if case let .gauge(gauge) = stack.children[2] { #expect(gauge.bind == .metric("cpu.core.3")) }
    if case let .list(list) = stack.children[3] {
        #expect(list.bind == .collection("items.Data"))
        if case let .button(button) = list.row {
            #expect(button.action.params?["id"] == .string("$item.id"))
            #expect(button.action.params?["where"] == .string("on Data"))
            // A parameter that is exactly one option keeps its type.
            #expect(button.action.params?["limit"] == .number(50))
        } else { Issue.record("row missing") }
    }
}

@Test func whenHidesStacksTheOptionsDontMeet() {
    let node = UINode.stack(StackNode(axis: .vertical, children: [
        .stack(StackNode(axis: .horizontal, children: [.text(TextNode(text: "Chart"))], when: ConfigCondition(key: "show", equals: .string("chart")))),
        .stack(StackNode(axis: .horizontal, children: [.text(TextNode(text: "Number"))], when: ConfigCondition(key: "show", equals: .string("number")))),
        .text(TextNode(text: "Always")),
    ]))
    guard case let .stack(chart) = node.applyingConfig(["show": .string("chart")]) else { Issue.record("not a stack"); return }
    #expect(chart.children.count == 2)
    #expect(chart.children.last == .text(TextNode(text: "Always")))
    if case let .stack(first) = chart.children.first { #expect(first.children == [.text(TextNode(text: "Chart"))]) }

    guard case let .stack(none) = node.applyingConfig([:]) else { Issue.record("not a stack"); return }
    #expect(none.children == [.text(TextNode(text: "Always"))])

    // A bool option matches its text form too.
    let toggled = UINode.stack(StackNode(axis: .vertical, children: [], when: ConfigCondition(key: "on", equals: .string("true"))))
    guard case let .stack(kept) = toggled.applyingConfig(["on": .bool(true)]) else { Issue.record("hidden"); return }
    #expect(kept.when != nil)
    // A hidden root becomes an empty stack.
    #expect(toggled.applyingConfig(["on": .bool(false)]) == .stack(StackNode(axis: .vertical, children: [])))
}

@Test func resolvedConfigurationFillsDefaults() throws {
    let definition = WidgetDefinition(id: "disk.overview", title: "Disk", root: .text(TextNode(text: "Disk")), options: [
        .picker("volume", "Volume", default: "Macintosh HD"),
        .slider("warnBelow", "Warn", default: 50, range: 10...500, step: 10),
    ])
    let message = try UICatalog.encoding(WidgetCatalog(catalogVersion: 1, widgets: [definition]))
    let text = try #require(message.definition)
    let widget = try #require(CatalogLoader.load(Data(text.utf8), rendererLevel: 2).widgets.first)
    let resolved = widget.resolvedConfiguration(["warnBelow": .number(100), "stray": .bool(true)])
    #expect(resolved == ["volume": .string("Macintosh HD"), "warnBelow": .number(100)])
}

private func rows(_ ids: [String]) -> [Row] { ids.map { Row(["id": .string($0)]) } }

@Test func pinnedRowIsAlwaysShown() {
    let all = rows(["mac", "pods", "desk", "wall", "kitchen"])
    // The pinned row past the limit takes the last place; order kept otherwise.
    #expect(ListRows.shown(all, limit: 3, pinnedField: "id", pinnedValue: "wall").map(\.stableID) == ["mac", "pods", "wall"])
    // Already within the limit: the first rows as they are.
    #expect(ListRows.shown(all, limit: 3, pinnedField: "id", pinnedValue: "pods").map(\.stableID) == ["mac", "pods", "desk"])
    // Small: just the current one.
    #expect(ListRows.shown(all, limit: 1, pinnedField: "id", pinnedValue: "kitchen").map(\.stableID) == ["kitchen"])
    // No pin, or nothing to cut.
    #expect(ListRows.shown(all, limit: 2, pinnedField: nil, pinnedValue: nil).map(\.stableID) == ["mac", "pods"])
    #expect(ListRows.shown(rows(["a", "b"]), limit: 3, pinnedField: "id", pinnedValue: "b").count == 2)
    #expect(ListRows.shown(all, limit: 3, pinnedField: "id", pinnedValue: "missing").map(\.stableID) == ["mac", "pods", "desk"])
}

@Test func thresholdsReadTheirBoundFromOptions() {
    let low = [Threshold(below: 50, level: .warning, configKey: "warnBelow")]
    #expect(Formatting.level(40, low) == .warning)
    #expect(Formatting.level(60, low) == .normal)
    // The option replaces the bound.
    #expect(Formatting.level(60, low, configuration: ["warnBelow": .number(100)]) == .warning)
    #expect(Formatting.level(40, low, configuration: ["warnBelow": .number(20)]) == .normal)

    var high = Threshold(atLeast: 70, level: .warning)
    high.configKey = "warnAt"
    #expect(Formatting.level(80, [high]) == .warning)
    #expect(Formatting.level(80, [high], configuration: ["warnAt": .number(90)]) == .normal)

    // "Below" picks the lowest bound it meets: 5 GB free is critical, 30 a warning.
    let disk = [Threshold(below: 50, level: .warning), Threshold(below: 10, level: .critical)]
    #expect(Formatting.level(5, disk) == .critical)
    #expect(Formatting.level(30, disk) == .warning)
    #expect(Formatting.level(80, disk) == .normal)
    // "At least" keeps the highest bound it meets.
    #expect(Formatting.level(95, [Threshold(atLeast: 0, level: .critical), Threshold(atLeast: 50, level: .normal)]) == .normal)
}

@Test func rowFieldsAsConditions() {
    #expect(ParamValue.bool(true).isTruthy)
    #expect(!ParamValue.bool(false).isTruthy)
    #expect(!ParamValue.string("").isTruthy)
    #expect(ParamValue.string("Volume is set on Wall Display").isTruthy)
    #expect(!ParamValue.number(0).isTruthy)
}

@Test func rowSplitTakesALeadingSymbol() {
    let line: [UINode] = [
        .symbol(SymbolNode(name: "speaker.wave.2", label: "Output", bind: .item("symbol"), tile: true)),
        .value(ValueNode(bind: .item("label"), format: .number)),
        .badge(BadgeNode(bind: .item("detail"))),
    ]
    let split = StackViewTestHook.rowSplit(line)
    #expect(split?.hasLeading == true)
    #expect(split?.captions == 1)
    #expect(split?.rest == 0)
}
