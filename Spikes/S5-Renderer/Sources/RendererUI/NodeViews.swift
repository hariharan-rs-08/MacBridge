import Charts
import RendererModel
import SwiftUI

/// Draws one element and, for layout elements, its children.
struct NodeView: View {
    let node: UINode
    let source: any WidgetDataSource

    var body: some View {
        switch node {
        case let .stack(node): StackView(node: node, source: source)
        case let .grid(node): GridView(node: node, source: source)
        case let .text(node): Text(node.text).font((node.style ?? .body).font)
        case let .value(node): ValueView(node: node, source: source)
        case let .gauge(node): GaugeView(node: node, source: source)
        case let .chart(node): ChartView(node: node, source: source)
        case let .button(node): ButtonView(node: node, source: source)
        case let .slider(node): SliderView(node: node, source: source)
        case let .toggle(node): ToggleView(node: node, source: source)
        case let .unknown(type): PlaceholderView(type: type)
        }
    }
}

@MainActor
private func currentValue(_ binding: DataBinding, _ source: any WidgetDataSource) -> Double? {
    switch binding {
    case let .metric(id): source.sample(for: id)?.value
    case let .state(path): source.state(for: path)?.number
    }
}

// MARK: - Layout

private struct StackView: View {
    let node: StackNode
    let source: any WidgetDataSource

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
            NodeView(node: child, source: source)
        }
    }
}

private struct GridView: View {
    let node: GridNode
    let source: any WidgetDataSource

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: node.columns)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(Array(node.children.enumerated()), id: \.offset) { _, child in
                NodeView(node: child, source: source)
            }
        }
    }
}

// MARK: - Display

private struct ValueView: View {
    let node: ValueNode
    let source: any WidgetDataSource

    var body: some View {
        let value = currentValue(node.bind, source)
        let text = value.map { Formatting.string($0, node.format) } ?? "–"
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

    var body: some View {
        let lower = node.range[0], upper = node.range[1]
        let value = currentValue(node.bind, source)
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
            AxisMarks(position: .leading) { mark in
                AxisGridLine()
                AxisValueLabel {
                    if let v = mark.as(Double.self) { Text(Formatting.string(v, format)).font(.caption2) }
                }
            }
        }
        .modifier(OptionalYDomain(range: node.range))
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

    var body: some View {
        Button {
            source.perform(node.action, controlValue: nil)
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
        .disabled(!source.isAvailable(node.action.op))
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
    @State private var dragging: Double?

    var body: some View {
        let lower = node.range[0], upper = node.range[1]
        let current = dragging ?? min(max(currentValue(node.bind, source) ?? lower, lower), upper)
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
                    source.perform(node.action, controlValue: .number(value))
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

    var body: some View {
        let isOn: Bool = {
            if case let .state(path) = node.bind { return source.state(for: path)?.bool ?? false }
            return false
        }()
        Toggle(node.label, isOn: Binding(
            get: { isOn },
            set: { source.perform(node.action, controlValue: .bool($0)) }
        ))
        .disabled(!source.isAvailable(node.action.op))
    }
}
