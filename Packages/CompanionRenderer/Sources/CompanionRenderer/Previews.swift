#if DEBUG
import BridgeDesign
import BridgeProtocol
import Foundation
import SwiftUI

/// Fixed values for previews: no Mac needed.
@MainActor
final class PreviewSource: WidgetDataSource {
    var samples: [String: MetricSample] = [:]
    var states: [String: StateValue] = [:]
    var collections: [String: [Row]] = [:]
    var actionStates: [String: ActionState] = [:]

    func sample(for metric: String) -> MetricSample? { samples[metric] }
    func state(for path: String) -> StateValue? { states[path] }
    func collection(for id: String) -> [Row] { collections[id] ?? [] }
    func isAvailable(_ operation: String) -> Bool { true }
    func actionState(_ operation: String, rowID: String?) -> ActionState {
        actionStates["\(operation)|\(rowID ?? "")"] ?? .idle
    }
    func perform(_ action: ActionRef, controlValue: ParamValue?, row: Row?) {}

    /// Five minutes of readings, one every 2 s.
    static func history(_ base: Double, _ swing: Double) -> [MetricPoint] {
        let end = Date()
        return (0...150).map { MetricPoint(at: end.addingTimeInterval(Double($0 - 150) * 2), value: base + swing * sin(Double($0) / 8)) }
    }
}

/// A widget checked the way the app checks the Mac's catalog.
private func card(_ id: String, _ title: String, _ root: UINode) -> ValidatedWidget {
    let catalog = WidgetCatalog(catalogVersion: 1, widgets: [WidgetDefinition(id: id, title: title, root: root)])
    guard let message = try? UICatalog.encoding(catalog), let definition = message.definition,
          let widget = CatalogLoader.load(Data(definition.utf8), rendererLevel: CompanionRendererModule.rendererLevel).widgets.first
    else { fatalError("Preview widget \(id) didn't load") }
    return widget
}

private let usage = [Threshold(atLeast: 70, level: .warning), Threshold(atLeast: 90, level: .critical)]

private let cpuCard = card("cpu.overview", "CPU", .stack(StackNode(axis: .vertical, spacing: .small, children: [
    .stack(StackNode(axis: .horizontal, children: [
        .gauge(GaugeNode(label: "CPU", bind: .metric("cpu.total"), range: [0, 100], format: .percent, thresholds: usage)),
        .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .value(ValueNode(label: "User", bind: .metric("cpu.user"), format: .percent)),
            .value(ValueNode(label: "System", bind: .metric("cpu.system"), format: .percent)),
            .chart(ChartNode(label: "CPU history", bind: .metric("cpu.total"), kind: .area, windowSeconds: 300, range: [0, 100], format: .percent)),
        ])),
    ])),
])))

private let batteryCard = card("power.overview", "Battery", .stack(StackNode(axis: .vertical, spacing: .small, children: [
    .progress(ProgressNode(label: "Battery", bind: .metric("power.battery"), range: [0, 100], format: .percent)),
    .stack(StackNode(axis: .horizontal, children: [
        .text(TextNode(text: "Thermal state", style: .caption)),
        .badge(BadgeNode(bind: .metric("thermal.state"))),
    ])),
])))

private let appsCard = card("apps.running", "Open Apps", .list(ListNode(bind: .collection("apps.running"), row: .stack(StackNode(axis: .horizontal, children: [
    .value(ValueNode(bind: .item("label"), format: .number)),
    .badge(BadgeNode(bind: .item("state"))),
    .button(ButtonNode(label: "Quit", symbol: "xmark.circle", action: ActionRef(op: "processes.quit", params: ["bundleID": .string("$item.id")]))),
])), limit: 30, emptyText: "No apps are open.")))

@MainActor
private func previewSource() -> PreviewSource {
    let source = PreviewSource()
    source.samples["cpu.total"] = MetricSample(value: 42, history: PreviewSource.history(38, 12))
    source.samples["cpu.user"] = MetricSample(value: 31)
    source.samples["cpu.system"] = MetricSample(value: 11)
    source.samples["power.battery"] = MetricSample(value: 82)
    source.states["thermal.state"] = .text("nominal")
    source.collections["apps.running"] = [
        Row(["id": .string("com.apple.dt.Xcode"), "label": .string("Xcode"), "state": .string("Running")]),
        Row(["id": .string("com.apple.Safari"), "label": .string("Safari"), "state": .string("Running")]),
        Row(["id": .string("com.apple.Terminal"), "label": .string("Terminal"), "state": .string("Running")]),
    ]
    source.actionStates["processes.quit|com.apple.dt.Xcode"] = .sending
    source.actionStates["processes.quit|com.apple.Terminal"] = .failed
    return source
}

#Preview("CPU, medium") {
    WidgetCard(widget: cpuCard, source: previewSource())
        .frame(width: 370, height: 172)
        .padding()
        .background(Theme.background)
        .appColour(.macBridge)
}

#Preview("Battery, small") {
    WidgetCard(widget: batteryCard, source: previewSource())
        .frame(width: 179, height: 172)
        .padding()
        .background(Theme.background)
        .appColour(.macBridge)
}

#Preview("Open apps, sending") {
    WidgetCard(widget: appsCard, source: previewSource())
        .frame(width: 370)
        .padding()
        .background(Theme.background)
        .appColour(.macBridge)
}

#Preview("CPU, stale") {
    WidgetCard(widget: cpuCard, source: previewSource())
        .frame(width: 370, height: 172)
        .padding()
        .background(Theme.background)
        .environment(\.widgetsAreStale, true)
        .appColour(.macBridge)
}

#Preview("CPU, largest text") {
    WidgetCard(widget: cpuCard, source: previewSource())
        .frame(width: 370)
        .padding()
        .background(Theme.background)
        .dynamicTypeSize(.accessibility5)
        .appColour(.macBridge)
}
// MARK: Sound Output (level 2: row actions, a pinned row, "All N")

private let outputLine: UINode = .stack(StackNode(axis: .horizontal, children: [
    .symbol(SymbolNode(name: "speaker.wave.2", label: "Output", bind: .item("symbol"), tile: true)),
    .value(ValueNode(bind: .item("label"), format: .number)),
    .badge(BadgeNode(bind: .item("detail"))),
]))

private func outputList(limit: Int) -> UINode {
    .list(ListNode(label: "Sound Output", bind: .collection("audio.outputs"), row: outputLine, limit: limit,
                   emptyText: "Add speakers in the Mac’s Sound settings.", showsAll: true,
                   pinned: RowMatch(field: "id", equalsState: "audio.output"),
                   rowAction: ActionRef(op: "audio.setOutput", params: ["id": .string("$item.id")])))
}

private let outputCard = card("audio.output", "Sound Output", outputList(limit: 3))
private let outputSmallCard = card("audio.output", "Sound Output", outputList(limit: 1))

@MainActor private func outputSource(switching: String? = nil, failed: String? = nil) -> PreviewSource {
    let source = PreviewSource()
    let outputs: [(String, String, String, String)] = [
        ("mac", "Mac Speakers", "Built-in", "desktopcomputer"), ("pods", "AirPods Pro", "Bluetooth", "headphones"),
        ("desk", "Desk Speakers", "USB", "hifispeaker"), ("wall", "Wall Display", "HDMI", "display"),
        ("kitchen", "Kitchen Speaker", "Bluetooth", "hifispeaker"),
    ]
    source.collections["audio.outputs"] = outputs.map {
        Row(["id": .string($0.0), "label": .string($0.1), "detail": .string($0.2), "symbol": .string($0.3), "isCurrent": .bool($0.0 == "wall")])
    }
    source.states["audio.output"] = .text("wall")
    if let switching { source.actionStates["audio.setOutput|\(switching)"] = .sending }
    if let failed { source.actionStates["audio.setOutput|\(failed)"] = .failed }
    return source
}

#Preview("Sound Output, medium") {
    VStack(spacing: Theme.Spacing.medium) {
        WidgetCard(widget: outputCard, source: outputSource())
        WidgetCard(widget: outputCard, source: outputSource(switching: "pods", failed: "desk"))
        WidgetCard(widget: outputSmallCard, source: outputSource(), size: .small)
    }
    .frame(width: 370)
    .padding()
    .background(Theme.background)
    .appColour(.macBridge)
}
#endif
