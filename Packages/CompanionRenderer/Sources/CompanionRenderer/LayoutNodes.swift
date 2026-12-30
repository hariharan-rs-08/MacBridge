import BridgeDesign
import BridgeProtocol
import SwiftUI

struct StackView: View {
    let node: StackNode
    let source: any WidgetDataSource
    let row: Row?
    let depth: Int

    @Environment(\.rowFailureText) private var failureText
    @Environment(\.inGlassGroup) private var inGlassGroup
    @Environment(\.hasTitleRow) private var hasTitleRow
    @Environment(\.rowSpokenField) private var spokenField
    @Environment(\.openRowDetails) private var openDetails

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
                        .fixedSize(horizontal: true, vertical: false)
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
            .modifier(RowTextAccessibility(spoken: spokenField.flatMap { row?[$0]?.plainText }, row: row, open: openDetails))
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

struct GridView: View {
    let node: GridNode
    let source: any WidgetDataSource
    let row: Row?
    let depth: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    var body: some View {
        // At the largest text sizes the grid becomes one column (S20).
        let count = typeSize.isAccessibilitySize ? 1 : fitting(max(1, node.columns))
        let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Spacing.medium, alignment: .topLeading), count: count)
        LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.related) {
            ForEach(Array(node.children.enumerated()), id: \.offset) { _, child in
                NodeView(node: child, source: source, row: row, depth: depth + 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// Level 9: as many columns as are at least `minColumnWidth` wide.
    private func fitting(_ columns: Int) -> Int {
        guard let minimum = node.minColumnWidth, minimum > 0, width > 0 else { return columns }
        let gap = Theme.Spacing.medium
        return max(1, min(columns, Int((width + gap) / (CGFloat(minimum) + gap))))
    }
}

/// Level 8: the row's text read as one sentence ("my-app, port 5173, …"),
/// with "Details" as its action when the row has a details sheet.
private struct RowTextAccessibility: ViewModifier {
    let spoken: String?
    let row: Row?
    let open: OpenRowDetailsAction?

    func body(content: Content) -> some View {
        if let spoken, !spoken.isEmpty {
            details(content.accessibilityElement(children: .ignore).accessibilityLabel(spoken))
        } else {
            details(content)
        }
    }

    @ViewBuilder
    private func details(_ view: some View) -> some View {
        if let open, let row {
            view.accessibilityAction(named: Text("Details", bundle: .module)) { open(row) }
        } else {
            view
        }
    }
}

extension ParamValue {
    /// The value as text without quotes.
    var plainText: String {
        if case let .string(text) = self { return text }
        return description
    }
}
