import BridgeDesign
import BridgeProtocol
import CompanionHost
import CompanionRenderer
import SwiftUI

/// The Mac's catalog, to add widgets to the current page (S08AddWidget).
/// Titles and descriptions come from the Mac; adding keeps the sheet open
/// so several can be added; widgets already on the page say "Added".
struct AddWidgetSheet: View {
    let model: DashboardsModel
    let widgets: LiveWidgets
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColour) private var appColour

    /// Everything the Mac offers that this app can draw.
    private var catalog: [ValidatedWidget] {
        widgets.widgets.filter { if case .rejected = $0.status { false } else { true } }
    }

    private var matches: [ValidatedWidget] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return catalog }
        return catalog.filter { "\($0.title) \($0.summary ?? "")".localizedStandardContains(query) }
    }

    private var onPage: Set<String> { Set(model.page?.widgets.map(\.kind) ?? []) }

    var body: some View {
        NavigationStack {
            List(matches) { widget in
                row(widget)
            }
            .overlay {
                if matches.isEmpty {
                    ContentUnavailableView("No widgets match.", systemImage: "magnifyingglass")
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search widgets"))
            .navigationTitle("Add Widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // A form sheet on iPad (P08Add); iPhone keeps the detents.
        .presentationSizing(.form)
    }

    private func row(_ widget: ValidatedWidget) -> some View {
        HStack(spacing: 13) {
            // A logo (Claude, Antigravity) when the app has it (level 6).
            WidgetIconView(widget: widget, colour: appColour.text)
                .frame(minWidth: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(widget.title)
                    .foregroundStyle(Theme.label)
                if let summary = widget.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if onPage.contains(widget.id) {
                Text("Added")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                    .padding(.trailing, Theme.Spacing.tight)
            } else {
                Button {
                    Log.ui.info("Add Widget: \(widget.id, privacy: .public)")
                    Task { await model.addWidget(kind: widget.id, size: widget.sizes.first ?? .medium) }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(appColour.text)
                        .frame(minWidth: Theme.minimumTarget, minHeight: Theme.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!model.pageHasRoom)
                .accessibilityLabel(Text("Add \(widget.title)"))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
