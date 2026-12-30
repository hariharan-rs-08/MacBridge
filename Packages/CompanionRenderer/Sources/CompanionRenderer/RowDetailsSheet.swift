import BridgeDesign
import BridgeProtocol
import SwiftUI

/// The row whose details are open.
struct DetailsRowID: Identifiable, Hashable {
    let id: String
}

/// Level 8: presents a list row's details (`ListNode.details`): a sheet from
/// a card, pushed inside the "All N" sheet's navigation (V16Details).
struct DetailsPresentation: ViewModifier {
    let list: ListNode
    let source: any WidgetDataSource
    let pushed: Bool
    @Binding var selection: DetailsRowID?
    @Environment(\.appColour) private var appColour
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.widgetTitle) private var widgetTitle

    func body(content: Content) -> some View {
        if let details = list.details {
            if pushed {
                content.navigationDestination(item: $selection) { item in
                    RowDetailsView(list: list, details: details, rowID: item.id, source: source, pushed: true)
                }
            } else {
                content.sheet(item: $selection) { item in
                    RowDetailsView(list: list, details: details, rowID: item.id, source: source, pushed: false)
                        .environment(\.widgetsAreStale, stale)
                        .environment(\.widgetTitle, widgetTitle)
                        .appColour(appColour)
                }
            }
        } else {
            content
        }
    }
}

/// One row's details: groups of label and value lines, then the row's
/// buttons, full width, and a note under them. It closes when the row goes
/// (the server stopped); a restarting row stays, so it stays open.
struct RowDetailsView: View {
    let list: ListNode
    let details: RowDetails
    let rowID: String
    let source: any WidgetDataSource
    let pushed: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.widgetsAreStale) private var stale

    private var row: Row? {
        guard case let .collection(id) = list.bind else { return nil }
        return source.collection(for: id).first { $0.stableID == rowID }
    }

    var body: some View {
        if pushed {
            content
        } else {
            NavigationStack {
                content.toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Done", bundle: .module)) { dismiss() }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var content: some View {
        let row = row
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.block) {
                if let row {
                    ForEach(Array(details.groups.enumerated()), id: \.offset) { _, group in
                        groupView(group, row: row)
                    }
                    if let actions = details.actions {
                        NodeView(node: actions, source: source, row: row, depth: 1)
                            .environment(\.detailButtons, true)
                            .disabled(stale)
                    }
                    if let field = details.noteField, let note = row[field]?.plainText, !note.isEmpty {
                        Text(note)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryLabel)
                            .padding(.horizontal, Theme.Spacing.margin)
                    }
                }
            }
            .padding(Theme.Spacing.margin)
        }
        .background(Theme.sheet)
        .navigationTitle(row?["label"]?.plainText ?? "")
        .navigationBarTitleDisplayModeInline()
        .onChange(of: row == nil) { _, gone in
            if gone { dismiss() }
        }
    }

    private func groupView(_ group: DetailGroup, row: Row) -> some View {
        let lines = group.lines.filter { !(row[$0.field]?.plainText ?? "").isEmpty }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                lineView(line, row: row)
                if index < lines.count - 1 {
                    Rectangle().fill(Theme.separator).frame(height: 1 / displayScale).accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.margin)
        .background(Theme.sheetCard, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    }

    private func lineView(_ line: DetailLine, row: Row) -> some View {
        let value = row[line.field]?.plainText ?? ""
        let note = line.noteField.flatMap { row[$0]?.plainText } ?? ""
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Theme.Spacing.medium))
        return VStack(alignment: .leading, spacing: 2) {
            layout {
                Text(line.label).font(.body).foregroundStyle(Theme.label)
                if !typeSize.isAccessibilitySize { Spacer(minLength: Theme.Spacing.medium) }
                Text(value).font(.body).foregroundStyle(Theme.secondaryLabel)
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
            }
            if !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(Theme.secondaryLabel)
            }
        }
        .padding(.vertical, 11)
        .frame(minHeight: Theme.minimumTarget)
        .accessibilityElement(children: .combine)
    }
}
