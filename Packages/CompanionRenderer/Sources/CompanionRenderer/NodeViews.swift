import Charts
import BridgeProtocol
import SwiftUI

/// Draws one element and, for layout elements, its children.
///
/// The look follows the design's widget anatomy (D3): one primary value at
/// Title size with a smaller unit, secondary rows with the label left and the
/// value right in Footnote, a chart that fills what is left, and controls at
/// least 44 pt high. Thresholds pair their colour with a tick or a triangle
/// and a word (D1).
struct NodeView: View {
    let node: UINode
    let source: any WidgetDataSource
    /// The list row this node is drawn for, if any.
    var row: Row? = nil
    /// 0 for the widget's root, 1 for its children, and so on.
    var depth: Int = 0

    var body: some View {
        switch node {
        case let .stack(node): StackView(node: node, source: source, row: row, depth: depth)
        case let .grid(node): GridView(node: node, source: source, row: row, depth: depth)
        case let .text(node): TextView(node: node)
        case let .value(node): ValueView(node: node, source: source, row: row, depth: depth)
        case let .gauge(node): GaugeView(node: node, source: source, row: row)
        case let .chart(node): ChartView(node: node, source: source)
        case let .button(node): ButtonView(node: node, source: source, row: row)
        case let .slider(node): SliderView(node: node, source: source, row: row)
        case let .toggle(node): ToggleView(node: node, source: source, row: row)
        case let .list(node): ListView(node: node, source: source)
        case let .picker(node): PickerView(node: node, source: source)
        case let .progress(node): ProgressBarView(node: node, source: source, row: row)
        case let .badge(node): BadgeView(node: node, source: source, row: row)
        case let .symbol(node): SymbolView(node: node, source: source, row: row)
        case let .artwork(node): ArtworkView(node: node, source: source, row: row)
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

/// What VoiceOver reads for a value: "old value" is added while stale (S07).
func spoken(_ text: String, stale: Bool) -> String {
    stale ? text + ", " + String(localized: "old value") : text
}

extension UINode {
    /// True when the tree draws its own primary value (a ring, a bar) or is a list.
    var hasPrimaryElement: Bool {
        switch self {
        case .gauge, .progress, .list: true
        default: children.contains { $0.hasPrimaryElement }
        }
    }
}

// MARK: - Shared pieces

/// One number at Title size with its unit smaller (D3).
struct PrimaryNumber: View {
    let text: String
    var font: Font = .title.weight(.bold)

    var body: some View {
        let parts = Formatting.split(text)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(parts.number).font(font)
            if !parts.unit.isEmpty {
                Text(parts.unit).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryLabel)
            }
        }
        .monospacedDigit()
        .foregroundStyle(Theme.label)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// A threshold as the design shows it: tick or triangle, word, colour.
struct ThresholdLabel: View {
    let level: ThresholdLevel
    /// Replaces the level's word ("Pressure: Normal", "Passed").
    var text: String? = nil
    var font: Font = .footnote.weight(.semibold)

    var body: some View {
        Label {
            Text(text ?? level.word)
        } icon: {
            Image(systemName: level.symbol).fontWeight(.bold)
        }
        .labelStyle(TightLabelStyle())
        .font(font)
        .foregroundStyle(level.color)
    }
}

struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

/// A linear bar: tertiary track, coloured fill.
struct Bar: View {
    let fraction: Double
    let colour: Color
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 8

    var body: some View {
        Capsule()
            .fill(Theme.tertiaryFill)
            .frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(colour)
                        .frame(width: max(height, proxy.size.width * min(max(fraction, 0), 1)))
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Layout

private struct StackView: View {
    let node: StackNode
    let source: any WidgetDataSource
    let row: Row?
    let depth: Int

    @Environment(\.rowFailureText) private var failureText
    @Environment(\.inGlassGroup) private var inGlassGroup
    @Environment(\.hasTitleRow) private var hasTitleRow

    /// The children drawn here: title-row chips go to the card's title.
    private var placed: [UINode] {
        hasTitleRow ? node.children.filter { !$0.isTitleRowItem } : node.children
    }

    var body: some View {
        if let field = node.whenItem, !(row?[field]?.isTruthy ?? false) {
            EmptyView()
        } else if let condition = node.whenState, !Self.stateMatches(condition, source) {
            EmptyView()
        } else if node.axis == .horizontal, !inGlassGroup, node.children.contains(where: \.isGlassButton) {
            glassGroup
        } else {
            stack
        }
    }

    /// `whenState`: the state value equals the condition's (a missing true
    /// or false counts as false, so "not playing" shows before the first update).
    @MainActor
    static func stateMatches(_ condition: ConfigCondition, _ source: any WidgetDataSource) -> Bool {
        let value = source.state(for: condition.key)
        switch condition.equals {
        case let .bool(expected): return (value?.bool ?? false) == expected
        case let .number(expected): return value?.number == expected
        case let .string(expected): return (value?.text ?? "") == expected
        }
    }

    /// Glass buttons in one row share one glass layer (D9: GlassEffectContainer).
    /// Its spacing is 0 so the separate buttons never melt into one shape.
    @ViewBuilder
    private var glassGroup: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) { stack }
                .environment(\.inGlassGroup, true)
        } else {
            stack.environment(\.inGlassGroup, true)
        }
    }

    private var stack: some View {
        stackContent.background {
            // Zero-size: each reports its text and level to the card's title row.
            if hasTitleRow {
                ForEach(Array(node.children.filter(\.isTitleRowItem).enumerated()), id: \.offset) { _, badge in
                    NodeView(node: badge, source: source, row: row, depth: depth + 1)
                }
            }
        }
    }

    @ViewBuilder
    private var stackContent: some View {
        let spacing = (node.spacing ?? .medium).points
        let nodes = placed
        switch node.axis {
        case .vertical where node.centred == true:
            // Level 6: centred in the card's remaining space.
            VStack(alignment: .center, spacing: spacing) { children(nodes) }
                .environment(\.centredText, true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        case .vertical:
            VStack(alignment: .leading, spacing: spacing) { children(nodes) }
        case .horizontal:
            if row != nil, let split = Self.rowSplit(nodes) {
                rowLayout(split, spacing: spacing)
            } else if Self.isLabelAndChip(nodes), let chip = nodes.last {
                // "Pressure … Normal": the label left, the chip right, like a value row (D3).
                HStack(spacing: spacing) {
                    children(Array(nodes.dropLast()))
                    Spacer(minLength: 8)
                    NodeView(node: chip, source: source, row: row, depth: depth + 1)
                }
            } else if node.spread == true, nodes.count >= 2, let last = nodes.last {
                // Level 6: the last child hugs the trailing edge ("45%" … limit
                // icon; Now Playing's Open Music). The others take the rest of the
                // width, so a stretching title keeps it all (no shared Spacer).
                HStack(spacing: spacing) {
                    HStack(spacing: spacing) { children(Array(nodes.dropLast())) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    NodeView(node: last, source: source, row: row, depth: depth + 1)
                }
            } else {
                HStack(spacing: spacing) { children(nodes) }
            }
        }
    }

    /// A caption followed by a status chip (Memory's Pressure).
    static func isLabelAndChip(_ nodes: [UINode]) -> Bool {
        guard nodes.count >= 2, case let .text(label) = nodes[0], case .badge = nodes[nodes.count - 1] else { return false }
        return label.style == .caption || label.style == .footnote
    }

    private func children(_ nodes: [UINode]) -> some View {
        ForEach(Array(Self.withoutRepeatedCaptions(nodes).enumerated()), id: \.offset) { _, child in
            NodeView(node: child, source: source, row: row, depth: depth + 1)
        }
    }

    /// A list row: its name with the status under it on the left, the rest
    /// (values, buttons) on the right, at least 44 pt high (S06Controls).
    private func rowLayout(_ split: RowSplit, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            if let leading = split.leading {
                NodeView(node: leading, source: source, row: row, depth: depth + 1)
            }
            VStack(alignment: .leading, spacing: 1) {
                NodeView(node: split.title, source: source, row: row, depth: depth + 1)
                    .environment(\.rowRole, .title)
                if let failureText {
                    Text(failureText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.critical)
                } else {
                    ForEach(Array(split.captions.enumerated()), id: \.offset) { _, caption in
                        NodeView(node: caption, source: source, row: row, depth: depth + 1)
                            .environment(\.rowRole, .caption)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            children(split.rest)
        }
        .frame(minHeight: Theme.minimumTarget)
    }

    /// A chart already says "Last 5 minutes" under itself; a caption node
    /// with the same words right after it (layouts written before that) is dropped.
    static func withoutRepeatedCaptions(_ nodes: [UINode]) -> [UINode] {
        var kept: [UINode] = []
        for node in nodes {
            if case let .text(text) = node, case let .chart(chart)? = kept.last,
               let seconds = chart.windowSeconds, text.text == Formatting.window(seconds) { continue }
            kept.append(node)
        }
        return kept
    }

    struct RowSplit {
        var leading: UINode?
        var title: UINode
        var captions: [UINode]
        var rest: [UINode]
    }

    /// The row's icon (a symbol first, level 2), its title (a value without
    /// a label) and the badges after it.
    nonisolated static func rowSplit(_ nodes: [UINode]) -> RowSplit? {
        var index = 0
        var leading: UINode?
        if let first = nodes.first {
            switch first {
            case .symbol, .artwork:     // an app's icon before its name (level 6)
                leading = first
                index = 1
            default: break
            }
        }
        guard index < nodes.count, case let .value(value) = nodes[index], value.label == nil else { return nil }
        let title = nodes[index]
        index += 1
        var captions: [UINode] = []
        while index < nodes.count, case .badge = nodes[index] {
            captions.append(nodes[index])
            index += 1
        }
        return RowSplit(leading: leading, title: title, captions: captions, rest: Array(nodes[index...]))
    }
}

/// Unit tests read the row split of the private stack view.
enum StackViewTestHook {
    static func rowSplit(_ nodes: [UINode]) -> (hasLeading: Bool, captions: Int, rest: Int)? {
        StackView.rowSplit(nodes).map { ($0.leading != nil, $0.captions.count, $0.rest.count) }
    }
}

private struct GridView: View {
    let node: GridNode
    let source: any WidgetDataSource
    let row: Row?
    let depth: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text sizes the grid becomes one column (S20).
        let count = typeSize.isAccessibilitySize ? 1 : max(1, node.columns)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading), count: count)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(Array(node.children.enumerated()), id: \.offset) { _, child in
                NodeView(node: child, source: source, row: row, depth: depth + 1)
            }
        }
    }
}

// MARK: - Display

private struct TextView: View {
    let node: TextNode

    var body: some View {
        let style = node.style ?? .body
        Text(node.text)
            .font(style.font)
            .foregroundStyle(style == .caption || style == .footnote ? Theme.secondaryLabel : Theme.label)
            .lineLimit(centred ? 3 : nil)
            .multilineTextAlignment(centred ? .center : .leading)
    }

    @Environment(\.centredText) private var centred
}

private struct ValueView: View {
    let node: ValueNode
    let source: any WidgetDataSource
    let row: Row?
    let depth: Int
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.promotesValues) private var promotesValues
    @Environment(\.rowRole) private var rowRole
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.widgetConfiguration) private var configuration
    @Environment(\.centredText) private var centred

    var body: some View {
        let value = currentValue(node.bind, source, row: row)
        let text = value.map { Formatting.string($0, node.format) } ?? currentText(node.bind, source, row: row) ?? "–"
        let level = value.map { Formatting.level($0, node.thresholds, configuration: configuration) } ?? .normal
        content(text: text, level: level)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(node.label ?? "")
            .accessibilityValue(spoken(text + level.spoken, stale: stale))
    }

    @ViewBuilder
    private func content(text: String, level: ThresholdLevel) -> some View {
        if node.style != nil || node.marquee == true {
            // Level 3: a text value in a text style (a song's title and artist).
            let style = node.style ?? .body
            if text.isEmpty {
                // Nothing to say right now (no time from macOS): no line at all.
                EmptyView()
            } else if style == .display {
                // Level 4: Battery's "51%", the unit as large as the number.
                DisplayNumber(text: text)
            } else if node.marquee == true {
                MarqueeText(text: text, font: style.valueFont, colour: style.valueColour)
            } else if centred {
                // Level 6: a centred message, up to 3 lines.
                Text(text).font(style.valueFont).foregroundStyle(style.valueColour)
                    .lineLimit(3).truncationMode(.tail)
                    .multilineTextAlignment(.center)
            } else if style == .subheadline || style == .footnote {
                // Short status text: as wide as it is, so a second part can follow
                // on the same line (Battery's "Not charging • On battery").
                Text(text).font(style.valueFont).foregroundStyle(style.valueColour)
                    .lineLimit(1).truncationMode(.tail)
            } else {
                Text(text).font(style.valueFont).foregroundStyle(style.valueColour)
                    .lineLimit(2).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if rowRole == .title {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.label)
        } else if let label = node.label, promotesValues, depth == 1, row == nil {
            // A primary value: Network's Down and Up.
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    PrimaryNumber(text: text)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    PrimaryNumber(text: text, font: .title2.weight(.bold))
                }
            }
        } else if let label = node.label {
            // A secondary row: label left, value right (D3); stacked at the
            // largest text sizes (S20).
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    valueText(text, level: level)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    Spacer(minLength: 8)
                    valueText(text, level: level)
                }
            }
        } else {
            valueText(text, level: level)
        }
    }

    @ViewBuilder
    private func valueText(_ text: String, level: ThresholdLevel) -> some View {
        if level == .normal {
            Text(text)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.label)
        } else {
            // A threshold value: the triangle and colour; the label is the word.
            ThresholdLabel(level: level, text: text).monospacedDigit()
        }
    }
}

private struct GaugeView: View {
    let node: GaugeNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.widgetConfiguration) private var configuration
    @ScaledMetric(relativeTo: .title) private var ringSize: CGFloat = 96

    var body: some View {
        let lower = node.range[0], upper = node.range[1]
        let value = currentValue(node.bind, source, row: row)
        let clamped = min(max(value ?? lower, lower), upper)
        let fraction = upper > lower ? (clamped - lower) / (upper - lower) : 0
        let format = node.format ?? .number
        let text = value.map { Formatting.string($0, format) } ?? "–"
        let level = Formatting.level(clamped, node.thresholds, configuration: configuration)
        // The app colour while normal; threshold colours only past a threshold.
        let colour = level == .normal ? appColour.fill : level.fill
        Group {
            if typeSize.isAccessibilitySize {
                // The ring becomes a bar at the largest text sizes (S20).
                VStack(alignment: .leading, spacing: 6) {
                    PrimaryNumber(text: text)
                    Bar(fraction: fraction, colour: colour)
                    if level != .normal { ThresholdLabel(level: level) }
                }
            } else {
                VStack(spacing: 6) {
                    ZStack {
                        Circle().stroke(Theme.tertiaryFill, lineWidth: ringSize * 0.11)
                        Circle()
                            .trim(from: 0, to: fraction)
                            .stroke(colour, style: StrokeStyle(lineWidth: ringSize * 0.11, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        PrimaryNumber(text: text)
                            .padding(ringSize * 0.14)
                    }
                    .frame(width: ringSize, height: ringSize)
                    .padding(ringSize * 0.055)
                    if level != .normal { ThresholdLabel(level: level) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label)
        .accessibilityValue(spoken(text + level.spoken, stale: stale))
    }
}

private struct ChartView: View {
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
        return VStack(alignment: .leading, spacing: 4) {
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

private struct PlaceholderView: View {
    let type: String

    var body: some View {
        Label("“\(type)” needs a newer app", systemImage: "square.dashed")
            .font(.footnote)
            .foregroundStyle(Theme.secondaryLabel)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                .foregroundStyle(Theme.separator))
    }
}

// MARK: - Input

private struct ButtonView: View {
    let node: ButtonNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour

    /// Red means something stops, closes or is deleted (D6).
    static let destructiveOperations: Set<String> = ["processes.quit", "developer.simulators.shutdown"]
    static let destructiveWords: Set<String> = ["quit", "force quit", "shut down", "stop", "delete", "remove", "eject"]

    private var isDestructive: Bool {
        Self.destructiveOperations.contains(node.action.op) || Self.destructiveWords.contains(node.label.lowercased())
    }

    private var iconOnly: Bool { node.iconOnly == true && node.symbol != nil }

    /// Rows show sending, done and failed in place of the button (S14);
    /// transport keys outside a list don't.
    private var showsState: Bool { row != nil || !iconOnly }

    var body: some View {
        let state = showsState ? source.actionState(node.action.op, rowID: row?.stableID) : .idle
        Group {
            switch state {
            case .idle: button
            case .sending: sending
            case .done: done
            case .failed: failed
            }
        }
        .frame(minHeight: Theme.minimumTarget)
        .animation(.default, value: state)
    }

    private func perform() {
        Log.renderer.debug("Button dispatched \(node.action.op, privacy: .public)")
        source.perform(node.action, controlValue: nil, row: row)
    }

    @ViewBuilder
    private var button: some View {
        let unavailable = !source.isAvailable(node.action.op) || source.isPending(node.action.op)
        if iconOnly, let symbol = node.symbol, let look = node.style {
            GlassCircleButton(symbol: symbol, label: node.label, prominent: look == .glassProminent,
                              dimmed: node.disabled == true, action: perform)
                .disabled(unavailable || node.disabled == true)
        } else if iconOnly, let symbol = node.symbol {
            // Every button is glass (2026-12-26): icons in a circle,
            // a smaller one in a list row.
            GlassCircleButton(symbol: symbol, label: node.label, prominent: false, dimmed: node.disabled == true,
                              destructive: isDestructive, side: row == nil ? GlassCircleButton.side : 34, action: perform)
                .disabled(unavailable || node.disabled == true)
        } else {
            // Text in a glass capsule (Open, Quit, Run, Start, Stop).
            GlassCapsuleButton(label: node.label, destructive: isDestructive, compact: row != nil, action: perform)
                .disabled(unavailable || node.disabled == true)
        }
    }

    private var sending: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small).tint(appColour.fill)
            if !iconOnly {
                Text(Self.progressVerb(node.label)).font(.subheadline).foregroundStyle(Theme.secondaryLabel)
            }
        }
        .frame(minWidth: Theme.minimumTarget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.progressVerb(node.label))
    }

    private var done: some View {
        Label("Done", systemImage: "checkmark")
            .labelStyle(iconOnly ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(TightLabelStyle()))
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.normal)
            .frame(minWidth: Theme.minimumTarget)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(node.label): Done")
    }

    /// "Failed" stays until the next action; tapping it tries again.
    private var failed: some View {
        Button(action: perform) {
            Label("Failed", systemImage: "exclamationmark.triangle")
                .labelStyle(iconOnly ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(TightLabelStyle()))
                .font(.footnote.weight(.semibold))
                .frame(minWidth: Theme.minimumTarget, minHeight: Theme.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.critical)
        .disabled(!source.isAvailable(node.action.op))
        .accessibilityLabel("\(node.label): Failed")
        .accessibilityHint("Tries again.")
    }

    /// "Quitting…", "Opening…" while the Mac works on it (S14Send).
    static func progressVerb(_ label: String) -> String {
        switch label.lowercased() {
        case "quit", "force quit": String(localized: "Quitting…")
        case "open": String(localized: "Opening…")
        case "open music": String(localized: "Opening Music…")
        case "run": String(localized: "Running…")
        case "boot": String(localized: "Booting…")
        case "shut down": String(localized: "Shutting down…")
        case "start": String(localized: "Starting…")
        case "stop": String(localized: "Stopping…")
        default: String(localized: "Sending…")
        }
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
    @Environment(\.appColour) private var appColour
    @Environment(\.widgetsAreStale) private var stale
    @State private var dragging: Double?
    @State private var editing = false
    @State private var lastSent: (value: Double, at: Date)?
    @State private var trailing: Task<Void, Never>?

    /// While dragging, the Mac follows: at most 5 values a second, and
    /// always the last one (the Mac limits a device to 10 a second).
    static let sendInterval: TimeInterval = 0.2

    private func send(_ value: Double) {
        trailing?.cancel()
        trailing = nil
        guard lastSent?.value != value else {
            if !editing { dragging = nil }
            return
        }
        let wait = Self.sendInterval - Date().timeIntervalSince(lastSent?.at ?? .distantPast)
        if wait <= 0 {
            dispatch(value)
        } else {
            trailing = Task {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                dispatch(value)
            }
        }
    }

    private func dispatch(_ value: Double) {
        lastSent = (value, Date())
        Log.renderer.debug("Slider dispatched \(node.action.op, privacy: .public)")
        source.perform(node.action, controlValue: .number(value), row: row)
        // Show the Mac's value again once the last one is sent.
        if !editing { dragging = nil }
    }

    var body: some View {
        let lower = node.range[0], upper = node.range[1]
        let current = dragging ?? min(max(currentValue(node.bind, source, row: row) ?? lower, lower), upper)
        let format = node.format ?? .number
        VStack(alignment: .leading, spacing: 2) {
            if node.symbol == nil {
            HStack(alignment: .firstTextBaseline) {
                Text(node.label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Formatting.string(current, format))
                    .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.label)
            }
            .accessibilityHidden(true)
            }
            HStack(spacing: 10) {
            // Rounded here, not with Slider's `step:`, which draws a tick per step.
            let step = node.step ?? (upper - lower) / 100
            Slider(
                value: Binding(get: { current }, set: {
                    let value = min(max(($0 / step).rounded() * step, lower), upper)
                    dragging = value
                    send(value)
                }),
                in: lower...upper
            ) {
                Text(node.label)
            } onEditingChanged: { isEditing in
                editing = isEditing
                if !isEditing, let value = dragging { send(value) }
            }
            .tint(appColour.fill)
            .frame(minHeight: Theme.minimumTarget)
            .accessibilityValue(spoken(Formatting.string(current, format), stale: stale))
            if let symbol = node.symbol {
                // Level 3: a symbol after the track instead of the label (WMedia).
                // The waves fill with the value, like the system volume slider.
                Image(systemName: symbol, variableValue: upper > lower ? (current - lower) / (upper - lower) : 1)
                    .font(.body)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(minWidth: 28)
                    .animation(.default, value: current)
                    .accessibilityHidden(true)
            }
            }
        }
        .disabled(!source.isAvailable(node.action.op))
    }
}

private struct ToggleView: View {
    let node: ToggleNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour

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
        if node.iconOnly == true, let symbol = node.symbol {
            IconToggle(isOn: isOn, symbol: symbol, onSymbol: node.onSymbol ?? symbol, label: node.label) {
                Log.renderer.debug("Toggle dispatched \(node.action.op, privacy: .public)")
                source.perform(node.action, controlValue: .bool(!isOn), row: row)
            }
            .disabled(!source.isAvailable(node.action.op))
        } else {
        Toggle(isOn: Binding(
            get: { isOn },
            set: {
                Log.renderer.debug("Toggle dispatched \(node.action.op, privacy: .public)")
                source.perform(node.action, controlValue: .bool($0), row: row)
            }
        )) {
            Text(node.label).font(.subheadline).foregroundStyle(Theme.label)
                .lineLimit(1)
                .fixedSize()
        }
        .fixedSize(horizontal: true, vertical: false)
        .tint(appColour.fill)
        .frame(minHeight: Theme.minimumTarget)
        .disabled(!source.isAvailable(node.action.op))
        }
    }
}

// MARK: - Collections and status

/// A list (S06Controls). Level 2: `limit` with `showsAll` shows the first
/// rows (the pinned one always among them) and offers the rest in a sheet;
/// `rowAction` makes each row a button, and with `pinned` the list is a
/// choice with a tick on the selected row (WOutput).
struct ListView: View {
    let node: ListNode
    let source: any WidgetDataSource
    /// In the "All N" sheet: every row, no header.
    var inSheet = false
    @Environment(\.widgetTitle) private var widgetTitle
    @Environment(\.showAllRows) private var showAllRows
    @Environment(\.appColour) private var appColour
    @Environment(\.displayScale) private var displayScale

    static let defaultLimit = 20

    private var allRows: [Row] {
        guard case let .collection(id) = node.bind else { return [] }
        return Array(source.collection(for: id).prefix(RendererLimits.standard.maxListRows))
    }

    /// The value the pinned row's field must have (the current output's ID).
    private var pinnedValue: String? {
        guard let pinned = node.pinned else { return nil }
        return source.state(for: pinned.equalsState)?.text
    }

    /// A one-row list with more behind it: the row, then "Change" (WOutput small).
    private var isCompactChoice: Bool { !inSheet && node.showsAll == true && node.limit == 1 }

    var body: some View {
        let all = allRows
        let rows = inSheet ? all : ListRows.shown(all, limit: node.limit ?? Self.defaultLimit,
                                                  pinnedField: node.pinned?.field, pinnedValue: pinnedValue)
        let hasMore = !inSheet && node.showsAll == true && all.count > rows.count
        let emptyText = node.emptyText ?? String(localized: "Nothing to show")
        if rows.isEmpty, emptyText.isEmpty, node.label == nil {
            // An agent's 0-or-1-row switch (Now Playing's volume): nothing.
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 0) {
                header
                if rows.isEmpty {
                    Text(emptyText)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    rowView(row, all: all)
                        .frame(minHeight: Theme.minimumTarget)
                    if index < rows.count - 1 {
                        // One device pixel: 1/3 pt was 0.67 px on a 2x screen (iPad) and
                        // rounded away under some rows.
                        Rectangle().fill(Theme.separator).frame(height: 1 / displayScale).accessibilityHidden(true)
                    }
                }
            }
            .preference(key: AllRowsPreference.self,
                        value: hasMore && !isCompactChoice ? AllRowsOffer(list: node, count: all.count) : nil)
        }
    }

    /// The list's label, unless it repeats the card's title or the sheet's.
    @ViewBuilder
    private var header: some View {
        if !inSheet, let label = node.label, label.caseInsensitiveCompare(widgetTitle) != .orderedSame {
            Text(label).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondaryLabel)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private func rowView(_ row: Row, all: [Row]) -> some View {
        if let action = node.rowAction {
            ChoiceRow(template: node.row, action: action, row: row, source: source,
                      selected: node.pinned != nil && ListRows.isPinned(row, field: node.pinned?.field, value: pinnedValue),
                      compact: isCompactChoice ? CompactChoice(all: all, list: node) : nil)
        } else if isCompactChoice, all.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                NodeView(node: node.row, source: source, row: row, depth: 1)
                ChangeButton(list: node)
            }
        } else {
            NodeView(node: node.row, source: source, row: row, depth: 1)
        }
    }
}

/// The small size's single row: how every row's action stands, and the
/// "Change" button that opens the whole list.
struct CompactChoice {
    let all: [Row]
    let list: ListNode
}

/// "Change", under the single row of a one-row choice (WOutput small).
private struct ChangeButton: View {
    let list: ListNode
    @Environment(\.showAllRows) private var showAllRows
    @Environment(\.appColour) private var appColour

    var body: some View {
        Button {
            showAllRows?(list)
        } label: {
            // Under the current output, as wide as the card (WOutput small).
            Text("Change")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(appColour.text)
                .frame(maxWidth: .infinity, minHeight: Theme.minimumTarget - 14)
        }
        .modifier(GlassButtonStyle(tint: appColour.text))
        .buttonBorderShape(.capsule)
        .disabled(showAllRows == nil)
    }
}

/// One row of a list whose rows are buttons (`ListNode.rowAction`): the
/// row's first line is the button; a tick marks the selected row; the tapped
/// row shows "Switching…" and, on failure, "Couldn’t switch. Is it on?"
/// until the next action (WOutput). Lines after the first (a slider) stay
/// their own controls.
private struct ChoiceRow: View {
    let template: UINode
    let action: ActionRef
    let row: Row
    let source: any WidgetDataSource
    let selected: Bool
    let compact: CompactChoice?
    @Environment(\.appColour) private var appColour

    /// The first line and the lines under it.
    private var parts: (head: UINode, tail: [UINode], spacing: CGFloat) {
        if case let .stack(stack) = template, stack.axis == .vertical, let first = stack.children.first {
            return (first, Array(stack.children.dropFirst()), (stack.spacing ?? .medium).points)
        }
        return (template, [], 0)
    }

    /// The compact row reflects any row's switch; others only their own.
    private var state: ActionState {
        guard let compact else { return source.actionState(action.op, rowID: row.stableID) }
        let states = compact.all.map { source.actionState(action.op, rowID: $0.stableID) }
        if states.contains(.sending) { return .sending }
        if states.contains(.failed) { return .failed }
        return .idle
    }

    var body: some View {
        let parts = parts
        let state = state
        VStack(alignment: .leading, spacing: parts.spacing) {
            // Small: the current output, then Change across the card.
            let line = compact == nil ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            line {
                Button {
                    guard !selected, state != .sending else { return }
                    Log.renderer.debug("Row action dispatched \(action.op, privacy: .public)")
                    source.perform(action, controlValue: nil, row: row)
                } label: {
                    HStack(spacing: 12) {
                        NodeView(node: parts.head, source: source, row: row, depth: 1)
                        if compact == nil { trailing(state) }
                    }
                    .frame(maxWidth: .infinity, minHeight: Theme.minimumTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!source.isAvailable(action.op))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityValue(spokenState(state))
                if let compact {
                    if state == .sending { switching } else if compact.all.count > 1 { ChangeButton(list: compact.list) }
                }
            }
            .environment(\.rowIsSelected, selected && state != .sending)
            .environment(\.rowFailureText, state == .failed
                         ? (compact == nil ? String(localized: "Couldn’t switch. Is it on?") : String(localized: "Couldn’t switch"))
                         : nil)
            ForEach(Array(parts.tail.enumerated()), id: \.offset) { _, line in
                NodeView(node: line, source: source, row: row, depth: 2)
            }
        }
        .animation(.default, value: state)
    }

    @ViewBuilder
    private func trailing(_ state: ActionState) -> some View {
        // No tick on the selected row: its filled tile shows it (and VoiceOver's "Selected").
        if state == .sending {
            switching
        }
    }

    private var switching: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small).tint(appColour.fill)
            Text("Switching…").font(.footnote).foregroundStyle(Theme.secondaryLabel)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Switching…"))
    }

    private func spokenState(_ state: ActionState) -> String {
        switch state {
        case .sending: String(localized: "Switching…")
        case .failed: String(localized: "Couldn’t switch. Is it on?")
        case .idle, .done: ""
        }
    }
}

/// A list offering "All N" in the card's title row (WOutput medium).
struct AllRowsOffer: Equatable, Sendable {
    let list: ListNode
    let count: Int
}

struct AllRowsPreference: PreferenceKey {
    static let defaultValue: AllRowsOffer? = nil
    static func reduce(value: inout AllRowsOffer?, nextValue: () -> AllRowsOffer?) {
        if value == nil { value = nextValue() }
    }
}

/// Every row of a list, in a sheet titled with the list's label (S21List).
/// It stays open after a tap, so people can hear the change and try another.
struct AllRowsSheet: View {
    let list: ListNode
    let title: String
    let source: any WidgetDataSource
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.related) {
                    ListView(node: list, source: source, inSheet: true)
                        .padding(.horizontal, Theme.Spacing.margin)
                        .padding(.vertical, 6)
                        .background(Theme.sheetCard, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    if let footer = list.emptyText, !footer.isEmpty, hasRows {
                        // How to get more in the list.
                        Text(footer)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryLabel)
                            .padding(.horizontal, Theme.Spacing.margin)
                    }
                }
                .padding(Theme.Spacing.margin)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.sheet)
            .navigationTitle(title)
            .navigationBarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }

    private var hasRows: Bool {
        guard case let .collection(id) = list.bind else { return false }
        return !source.collection(for: id).isEmpty
    }

    /// Fitted to the rows (plus the bar), medium and large.
    private var detents: Set<PresentationDetent> {
        guard let contentHeight else { return [.medium, .large] }
        return [.height(contentHeight + 64), .medium, .large]
    }
}

private extension View {
    @ViewBuilder
    func navigationBarTitleDisplayModeInline() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

private struct PickerView: View {
    let node: PickerNode
    let source: any WidgetDataSource
    @Environment(\.appColour) private var appColour

    var body: some View {
        let options: [Row] = {
            guard case let .state(path) = node.options else { return [] }
            return source.state(for: path)?.rows ?? []
        }()
        let selected: String = {
            guard case let .state(path) = node.bind else { return "" }
            return source.state(for: path)?.text ?? ""
        }()
        LabeledContent {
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
            .labelsHidden()
            .tint(appColour.text)
        } label: {
            Text(node.label).font(.subheadline).foregroundStyle(Theme.label)
        }
        .frame(minHeight: Theme.minimumTarget)
        .disabled(!source.isAvailable(node.action.op) || options.isEmpty)
    }
}

private struct ProgressBarView: View {
    let node: ProgressNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.widgetTitle) private var widgetTitle
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let range = node.range ?? [0, 1]
        let value = currentValue(node.bind, source, row: row)
        let clamped = min(max(value ?? range[0], range[0]), range[1])
        let fraction = range[1] > range[0] ? (clamped - range[0]) / (range[1] - range[0]) : 0
        let text = value.map { Formatting.string($0, node.format ?? .number) } ?? "–"
        // "Battery 82%" under the title "Battery" repeats it: drop the label.
        let label: String? = node.label.caseInsensitiveCompare(widgetTitle) == .orderedSame ? nil : node.label
        // Level 4: a level from data colours the fill instead of the app colour.
        let colour = ThresholdLevel.bound(node.levelBind, source, row: row)?.fill ?? appColour.fill
        VStack(alignment: .leading, spacing: 6) {
            if node.barOnly == true {
                EmptyView()
            } else if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 0) {
                    if let label { Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel) }
                    PrimaryNumber(text: text)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    PrimaryNumber(text: text)
                    if let label { Text(label).font(.footnote).foregroundStyle(Theme.secondaryLabel) }
                }
            }
            Bar(fraction: fraction, colour: colour)
                .animation(.default, value: fraction)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.label)
        .accessibilityValue(spoken(text, stale: stale))
    }
}

private struct BadgeView: View {
    let node: BadgeNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.rowRole) private var rowRole
    @Environment(\.widgetConfiguration) private var configuration
    @Environment(\.hasTitleRow) private var hasTitleRow

    var body: some View {
        let number = node.bind.flatMap { currentValue($0, source, row: row) }
        let text = node.text ?? node.bind.flatMap { currentText($0, source, row: row) } ?? "–"
        let level: ThresholdLevel? = node.level
            ?? (node.thresholds != nil ? number.map { Formatting.level($0, node.thresholds, configuration: configuration) } : nil)
            ?? node.levels?.first { $0.key.caseInsensitiveCompare(text) == .orderedSame }?.value
            ?? ThresholdLevel.from(text: text)
        let shown = Self.sentenceCase(text)
        let symbol = node.symbols?.first { $0.key.caseInsensitiveCompare(text) == .orderedSame }?.value
        let style = node.style ?? .plain
        if node.inTitleRow == true, hasTitleRow {
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .preference(key: TitleBadgePreference.self,
                            value: TitleBadge(text: shown, level: level, symbol: symbol, style: style))
        } else if shown.isEmpty {
            // No time from macOS yet: nothing, not an empty chip.
            EmptyView()
        } else if style == .banner {
            FilledBadge(badge: TitleBadge(text: shown, level: level, symbol: symbol, style: style), wide: true)
        } else if style == .chip {
            FilledBadge(badge: TitleBadge(text: shown, level: level, symbol: symbol, style: style), wide: false)
        } else {
            inPlace(shown, level: level)
        }
    }

    private func inPlace(_ shown: String, level: ThresholdLevel?) -> some View {
        Group {
            if let level {
                ThresholdLabel(level: level, text: shown,
                               font: rowRole == .caption ? .caption.weight(.semibold) : .footnote.weight(.semibold))
            } else {
                // Not a level (a branch, "Booted"): plain secondary text.
                Text(shown)
                    .font(rowRole == .caption ? .caption : .footnote)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(shown + (level?.spoken ?? ""), stale: stale))
    }

    /// Level words macOS reports (memory pressure, thermal state).
    static func level(forText text: String) -> ThresholdLevel {
        ThresholdLevel.from(text: text) ?? .normal
    }

    /// "normal" → "Normal"; other text stays as it is.
    static func sentenceCase(_ text: String) -> String {
        guard ThresholdLevel.from(text: text) != nil, let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

private struct SymbolView: View {
    let node: SymbolNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour
    @Environment(\.rowIsSelected) private var selected
    @Environment(\.hasTitleRow) private var hasTitleRow
    @ScaledMetric(relativeTo: .subheadline) private var tileSize: CGFloat = 30
    /// A built-in icon matches an SF Symbol at body size.
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 20

    private func colour(_ bound: ThresholdLevel?) -> Color {
        bound?.fill ?? node.level?.color ?? (node.labelColour == true ? Theme.label : appColour.text)
    }

    /// The bound name when it is a plausible SF Symbol name, else `name`.
    private var name: String {
        guard let bind = node.bind, let text = currentText(bind, source, row: row), Self.isSymbolName(text) else { return node.name }
        return text
    }

    static func isSymbolName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 64 && text.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "." }
    }

    var body: some View {
        let bound = ThresholdLevel.bound(node.levelBind, source, row: row)
        if node.inTitleRow == true, hasTitleRow {
            // Level 4: the card's title symbol (Battery's level icon).
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .preference(key: TitleSymbolPreference.self,
                            value: TitleSymbol(name: name, colour: bound?.fill, icon: BundledIcon.available(node.image)))
        } else if node.tile == true {
            // A rounded tile: the app colour on the selected row (WOutput).
            Image(systemName: name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? appColour.onFill : Theme.secondaryLabel)
                .frame(width: tileSize, height: tileSize)
                .background(selected ? appColour.fill : Theme.tertiaryFill,
                            in: RoundedRectangle(cornerRadius: tileSize * 0.27, style: .continuous))
                .accessibilityHidden(true)
        } else if let icon = BundledIcon.available(node.image) {
            // Level 6: a built-in icon (the 5-hour limit glyph).
            icon.image
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(colour(bound))
                .accessibilityLabel(node.label)
        } else {
            Image(systemName: name)
                .foregroundStyle(colour(bound))
                .accessibilityLabel(node.label)
        }
    }
}
