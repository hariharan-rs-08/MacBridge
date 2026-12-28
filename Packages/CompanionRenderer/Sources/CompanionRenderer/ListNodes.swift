import BridgeDesign
import BridgeProtocol
import SwiftUI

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
        let emptyText = node.emptyText ?? String(localized: "Nothing to show", bundle: .module)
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
                .padding(.bottom, Theme.Spacing.tight)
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
            VStack(alignment: .leading, spacing: Theme.Spacing.related) {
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
            Text("Change", bundle: .module)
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
            let line = compact == nil ? AnyLayout(HStackLayout(spacing: Theme.Spacing.medium)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Spacing.related))
            line {
                Button {
                    guard !selected, state != .sending else { return }
                    Log.renderer.debug("Row action dispatched \(action.op, privacy: .public)")
                    source.perform(action, controlValue: nil, row: row)
                } label: {
                    HStack(spacing: Theme.Spacing.medium) {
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
                         ? (compact == nil ? String(localized: "Couldn’t switch. Is it on?", bundle: .module) : String(localized: "Couldn’t switch", bundle: .module))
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
        HStack(spacing: Theme.Spacing.close) {
            ProgressView().controlSize(.small).tint(appColour.fill)
            Text("Switching…", bundle: .module).font(.footnote).foregroundStyle(Theme.secondaryLabel)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Switching…", bundle: .module))
    }

    private func spokenState(_ state: ActionState) -> String {
        switch state {
        case .sending: String(localized: "Switching…", bundle: .module)
        case .failed: String(localized: "Couldn’t switch. Is it on?", bundle: .module)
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
                        .padding(.vertical, Theme.Spacing.close)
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
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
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

extension View {
    @ViewBuilder
    func navigationBarTitleDisplayModeInline() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
