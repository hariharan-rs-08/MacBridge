import BridgeDesign
import BridgeProtocol
import Charts
import SwiftUI

struct ChartView: View {
    let node: ChartNode
    let source: any WidgetDataSource
    @Environment(\.appColour) private var appColour
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Small charts are dropped at the largest text sizes (S20).
        if !typeSize.isAccessibilitySize { chart }
    }

    private var chart: some View {
        let shown = sample?.chart(seconds: node.windowSeconds ?? Self.defaultWindow)
        let points = shown?.points ?? []
        let format = node.format ?? .number
        let style = SeriesStyle(label: node.label, colour: appColour.fill)
        return VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
            Chart(points, id: \.at) { point in
                switch node.kind ?? .line {
                case .line:
                    LineMark(x: .value("Time", point.at), y: .value(node.label, point.value))
                        .foregroundStyle(style.colour)
                        .lineStyle(style.stroke)
                case .area:
                    AreaMark(x: .value("Time", point.at), y: .value(node.label, point.value))
                        .foregroundStyle(style.colour.opacity(0.2))
                    LineMark(x: .value("Time", point.at), y: .value(node.label, point.value))
                        .foregroundStyle(style.colour)
                        .lineStyle(style.stroke)
                case .bar:
                    BarMark(x: .value("Time", point.at), y: .value(node.label, point.value))
                        .foregroundStyle(style.colour)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .modifier(OptionalYDomain(range: node.range))
            // The whole window, so a chart that has just started fills from the right.
            .modifier(OptionalXDomain(range: shown?.range))
            // Fills what is left of the card (D3).
            .frame(minHeight: 44, idealHeight: 72, maxHeight: .infinity)
            if let seconds = node.windowSeconds {
                Text(Formatting.window(seconds)).font(.caption).foregroundStyle(Theme.secondaryLabel)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label)
        .accessibilityValue(spoken(summary(points.map(\.value), format), stale: stale))
    }

    /// Seconds shown when the definition names no window.
    static let defaultWindow = 120

    private var sample: MetricSample? {
        if case let .metric(id) = node.bind { return source.sample(for: id) }
        return nil
    }

    private func summary(_ values: [Double], _ format: ValueFormat) -> String {
        guard let last = values.last, let low = values.min(), let high = values.max() else { return "No data" }
        return "Now \(Formatting.string(last, format)), lowest \(Formatting.string(low, format)), highest \(Formatting.string(high, format))"
    }
}

/// How a series is drawn: user and system differ in lightness, "up" is
/// dashed (D3), so series never rely on colour alone.
struct SeriesStyle {
    let colour: Color
    let stroke: StrokeStyle

    init(label: String, colour: Color) {
        let words = Set(label.lowercased().split { !$0.isLetter }.map(String.init))
        let lighter = words.contains("system")
        let dashed = words.contains("up") || words.contains("upload") || words.contains("sent")
        self.colour = lighter ? colour.opacity(0.55) : colour
        self.stroke = StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round, dash: dashed ? [5, 4] : [])
    }
}

private struct OptionalYDomain: ViewModifier {
    let range: [Double]?
    func body(content: Content) -> some View {
        if let range, range.count == 2 { content.chartYScale(domain: range[0]...range[1]) } else { content }
    }
}

private struct OptionalXDomain: ViewModifier {
    let range: ClosedRange<Date>?
    func body(content: Content) -> some View {
        if let range { content.chartXScale(domain: range) } else { content }
    }
}
