import Charts
import BridgeProtocol
import SwiftUI

/// Draws one element and, for layout elements, its children.
struct NodeView: View {
    let node: UINode
    let source: any WidgetDataSource
    /// The list row this node is drawn for, if any.
    var row: Row? = nil

    var body: some View {
        switch node {
        case let .stack(node): StackView(node: node, source: source, row: row)
        case let .grid(node): GridView(node: node, source: source, row: row)
        case let .text(node): Text(node.text).font((node.style ?? .body).font)
        case let .value(node): ValueView(node: node, source: source, row: row)
        case let .gauge(node): GaugeView(node: node, source: source, row: row)
        case let .chart(node): ChartView(node: node, source: source)
        case let .button(node): ButtonView(node: node, source: source, row: row)
        case let .slider(node): SliderView(node: node, source: source, row: row)
        case let .toggle(node): ToggleView(node: node, source: source, row: row)
        case let .list(node): ListView(node: node, source: source)
        case let .picker(node): PickerView(node: node, source: source)
        case let .progress(node): ProgressBarView(node: node, source: source, row: row)
        case let .badge(node): BadgeView(node: node, source: source, row: row)
        case let .symbol(node): SymbolView(node: node)
        case let .unknown(type): PlaceholderView(type: type)
        }
    }
}

@MainActor
func currentValue(_ binding: DataBinding, _ source: any WidgetDataSource, row: Row? = nil) -> Double? {
    switch binding {
    case let .metric(id): source.sample(for: id)?.value
    case let .state(path): source.state(for: path)?.number
    case .collection: nil
    case let .item(field):
        switch row?[field] {
        case let .number(value): value
        case let .bool(value): value ? 1 : 0
        default: nil
        }
    }
}

@MainActor
func currentText(_ binding: DataBinding, _ source: any WidgetDataSource, row: Row? = nil) -> String? {
    switch binding {
    case let .metric(id): source.sample(for: id).map { $0.value.formatted() } ?? source.state(for: id)?.text
    case let .state(path): source.state(for: path)?.text
    case .collection: nil
    case let .item(field):
        switch row?[field] {
        case let .string(text): text
        case let .number(value): value.formatted()
        case let .bool(value): value ? "On" : "Off"
        case nil: nil
        }
    }
}

// MARK: - Layout

private struct StackView: View {
    let node: StackNode
    let source: any WidgetDataSource
    let row: Row?

    var body: some View {
        let spacing = (node.spacing ?? .medium).points
        switch node.axis {
        case .vertical:
            VStack(alignment: .leading, spacing: spacing) { children }
        case .horizontal:
            HStack(spacing: spacing) { children }
        }
    }

    private var children: some View {
        ForEach(Array(node.children.enumerated()), id: \.offset) { _, child in
            NodeView(node: child, source: source, row: row)
        }
    }
}

private struct GridView: View {
    let node: GridNode
    let source: any WidgetDataSource
    let row: Row?

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: node.columns)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(Array(node.children.enumerated()), id: \.offset) { _, child in
                NodeView(node: child, source: source, row: row)
            }
        }
    }
}

// MARK: - Display

private struct ValueView: View {
    let node: ValueNode
    let source: any WidgetDataSource
    let row: Row?

    var body: some View {
        let value = currentValue(node.bind, source, row: row)
        let text = value.map { Formatting.string($0, node.format) } ?? currentText(node.bind, source, row: row) ?? "–"
        let level = value.map { Formatting.level($0, node.thresholds) } ?? .normal
        HStack {
            if let label = node.label {
                Text(label).foregroundStyle(.secondary)
                Spacer(minLength: 8)
            }
            Text(text)
                .monospacedDigit()
                .foregroundStyle(level == .normal ? Color.primary : level.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label ?? "")
        .accessibilityValue(text + level.spoken)
    }
}

private struct GaugeView: View {
    let node: GaugeNode
    let source: any WidgetDataSource
    let row: Row?

    var body: some View {
        let lower = node.range[0], upper = node.range[1]
        let value = currentValue(node.bind, source, row: row)
        let clamped = min(max(value ?? lower, lower), upper)
        let format = node.format ?? .number
        let text = value.map { Formatting.string($0, format) } ?? "–"
        let level = Formatting.level(clamped, node.thresholds)
        Gauge(value: clamped, in: lower...upper) {
            Text(node.label)
        } currentValueLabel: {
            Text(text).monospacedDigit()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(level.color)
        .scaleEffect(1.3)
        .frame(width: 84, height: 84)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label)
        .accessibilityValue(text + level.spoken)
    }
}

private struct ChartView: View {
    let node: ChartNode
    let source: any WidgetDataSource

    var body: some View {
        let history = Array((bindingHistory ?? []).suffix(node.windowSeconds ?? 60))
        let format = node.format ?? .number
        let points = Array(history.enumerated())
        Chart(points, id: \.offset) { index, value in
            switch node.kind ?? .line {
            case .line: LineMark(x: .value("Time", index), y: .value(node.label, value))
            case .area: AreaMark(x: .value("Time", index), y: .value(node.label, value))
            case .bar: BarMark(x: .value("Time", index), y: .value(node.label, value))
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine()
                AxisValueLabel {
                    if let v = mark.as(Double.self) { Text(Formatting.string(v, format)).font(.caption2) }
                }
            }
        }
        .modifier(OptionalYDomain(range: node.range))
        // Axis labels stay legible at the largest text sizes; the spoken
        // summary carries the values for VoiceOver.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(height: 90)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label)
        .accessibilityValue(summary(history, format))
    }

    private var bindingHistory: [Double]? {
        if case let .metric(id) = node.bind { return source.sample(for: id)?.history }
        return nil
    }

    private func summary(_ values: [Double], _ format: ValueFormat) -> String {
        guard let last = values.last, let low = values.min(), let high = values.max() else { return "No data" }
        return "Now \(Formatting.string(last, format)), lowest \(Formatting.string(low, format)), highest \(Formatting.string(high, format))"
    }
}

private struct OptionalYDomain: ViewModifier {
    let range: [Double]?
    func body(content: Content) -> some View {
        if let range, range.count == 2 { content.chartYScale(domain: range[0]...range[1]) } else { content }
    }
}

private struct PlaceholderView: View {
    let type: String

    var body: some View {
        Label("“\(type)” needs a newer app", systemImage: "square.dashed")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.secondary))
    }
}

// MARK: - Input

private struct ButtonView: View {
    let node: ButtonNode
    let source: any WidgetDataSource
    let row: Row?

    var body: some View {
        Button {
            Log.renderer.debug("Button dispatched \(node.action.op, privacy: .public)")
            source.perform(node.action, controlValue: nil, row: row)
        } label: {
            if let symbol = node.symbol {
                Label(node.label, systemImage: symbol)
                    .labelStyle(node.iconOnly == true ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
                    .font(node.iconOnly == true ? .title2 : .body)
            } else {
                Text(node.label)
            }
        }
        .buttonStyle(.bordered)
        .disabled(!source.isAvailable(node.action.op) || source.isPending(node.action.op))
        .accessibilityLabel(node.label)
    }
}

private struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

private struct SliderView: View {
    let node: SliderNode
    let source: any WidgetDataSource
    let row: Row?
    @State private var dragging: Double?

    var body: some View {
        let lower = node.range[0], upper = node.range[1]
        let current = dragging ?? min(max(currentValue(node.bind, source, row: row) ?? lower, lower), upper)
        let format = node.format ?? .number
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(node.label).foregroundStyle(.secondary)
                Spacer()
                Text(Formatting.string(current, format)).monospacedDigit()
            }
            .accessibilityHidden(true)
            // Rounded here, not with Slider's `step:`, which draws a tick per step.
            let step = node.step ?? (upper - lower) / 100
            Slider(
                value: Binding(get: { current }, set: { dragging = min(max(($0 / step).rounded() * step, lower), upper) }),
                in: lower...upper
            ) {
                Text(node.label)
            } onEditingChanged: { editing in
                if !editing, let value = dragging {
                    Log.renderer.debug("Slider dispatched \(node.action.op, privacy: .public)")
                    source.perform(node.action, controlValue: .number(value), row: row)
                    dragging = nil
                }
            }
            .accessibilityValue(Formatting.string(current, format))
        }
        .disabled(!source.isAvailable(node.action.op))
    }
}

private struct ToggleView: View {
    let node: ToggleNode
    let source: any WidgetDataSource
    let row: Row?

    var body: some View {
        // Shows the Mac's confirmed state; changes are sent through the data
        // source, which coalesces fast repeats (S5 finding 6).
        let isOn: Bool = {
            switch node.bind {
            case let .state(path): return source.state(for: path)?.bool ?? false
            case let .item(field): if case let .bool(value) = row?[field] { return value } else { return false }
            default: return false
            }
        }()
        Toggle(node.label, isOn: Binding(
            get: { isOn },
            set: {
                Log.renderer.debug("Toggle dispatched \(node.action.op, privacy: .public)")
                source.perform(node.action, controlValue: .bool($0), row: row)
            }
        ))
        .disabled(!source.isAvailable(node.action.op))
    }
}

// MARK: - Collections and status

private struct ListView: View {
    let node: ListNode
    let source: any WidgetDataSource

    var body: some View {
        let rows: [Row] = {
            guard case let .collection(id) = node.bind else { return [] }
            return Array(source.collection(for: id).prefix(node.limit ?? 20))
        }()
        VStack(alignment: .leading, spacing: 8) {
            if let label = node.label { Text(label).font(.headline) }
            if rows.isEmpty {
                Text(node.emptyText ?? "Nothing to show").foregroundStyle(.secondary).font(.callout)
            }
            ForEach(rows) { row in
                NodeView(node: node.row, source: source, row: row)
                if row.id != rows.last?.id { Divider() }
            }
        }
    }
}

private struct PickerView: View {
    let node: PickerNode
    let source: any WidgetDataSource

    var body: some View {
        let options: [Row] = {
            guard case let .state(path) = node.options else { return [] }
            return source.state(for: path)?.rows ?? []
        }()
        let selected: String = {
            guard case let .state(path) = node.bind else { return "" }
            return source.state(for: path)?.text ?? ""
        }()
        Picker(node.label, selection: Binding(
            get: { selected },
            set: {
                Log.renderer.debug("Picker dispatched \(node.action.op, privacy: .public)")
                source.perform(node.action, controlValue: .string($0), row: nil)
            }
        )) {
            ForEach(options) { option in
                Text(option["label"].map { if case let .string(s) = $0 { s } else { $0.description } } ?? option.id)
                    .tag(option.id)
            }
        }
        .disabled(!source.isAvailable(node.action.op) || options.isEmpty)
    }
}

private struct ProgressBarView: View {
    let node: ProgressNode
    let source: any WidgetDataSource
    let row: Row?

    var body: some View {
        let range = node.range ?? [0, 1]
        let value = currentValue(node.bind, source, row: row)
        let clamped = min(max(value ?? range[0], range[0]), range[1])
        let text = value.map { Formatting.string($0, node.format ?? .number) } ?? "–"
        ProgressView(value: clamped - range[0], total: range[1] - range[0]) {
            HStack {
                Text(node.label)
                Spacer()
                Text(text).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label)
        .accessibilityValue(text)
    }
}

private struct BadgeView: View {
    let node: BadgeNode
    let source: any WidgetDataSource
    let row: Row?

    var body: some View {
        let number = node.bind.flatMap { currentValue($0, source, row: row) }
        let text = node.text ?? node.bind.flatMap { currentText($0, source, row: row) } ?? "–"
        let level = node.level ?? number.map { Formatting.level($0, node.thresholds) } ?? Self.level(forText: text)
        Text(text.capitalized)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(level.color)
            .background(level.color.opacity(0.15), in: Capsule())
            .accessibilityLabel(text + level.spoken)
    }

    /// Level words macOS reports (memory pressure, thermal state).
    static func level(forText text: String) -> ThresholdLevel {
        switch text.lowercased() {
        case "warning", "warn", "fair", "serious": .warning
        case "critical": .critical
        default: .normal
        }
    }
}

private struct SymbolView: View {
    let node: SymbolNode

    var body: some View {
        Image(systemName: node.name)
            .foregroundStyle(node.level?.color ?? .primary)
            .accessibilityLabel(node.label)
    }
}
