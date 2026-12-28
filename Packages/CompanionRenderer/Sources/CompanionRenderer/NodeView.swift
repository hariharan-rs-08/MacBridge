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
    stale ? text + ", " + String(localized: "old value", bundle: .module) : text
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
