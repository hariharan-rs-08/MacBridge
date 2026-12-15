import BridgeProtocol
import CompanionHost
import CompanionRenderer
import SwiftUI
import UniformTypeIdentifiers

/// The Mac's dashboards (FR-09, docs 4.10): one tab per page of the selected
/// dashboard (Activity, Controls, …), each a scrolling grid of widgets laid
/// out in columns (2 on iPhone, 4 on iPad), editable.
struct DashboardView<Header: View>: View {
    let controller: CompanionController
    let connected: Bool
    let title: String
    let more: MoreActions
    /// Status, banners and notices, shown at the top of every tab.
    @ViewBuilder let header: () -> Header
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var addingWidget = false
    @State private var naming: NamePrompt?
    @State private var importing = false
    @State private var exportFile: URL?

    private var model: DashboardsModel { controller.dashboards }
    private var widgets: LiveWidgets { controller.widgets }

    struct NamePrompt: Identifiable {
        let id = UUID()
        let title: String
        var text: String
        let apply: (String) async -> Void
    }

    var body: some View {
        tabs
        .background { pageShortcuts }
        .sheet(isPresented: $addingWidget) { AddWidgetSheet(widgets: widgets) { kind in Task { await model.addWidget(kind: kind) } } }
        .alert(naming?.title ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: Binding(get: { naming?.text ?? "" }, set: { naming?.text = $0 }))
            Button("Cancel", role: .cancel) { naming = nil }
            Button("Save") {
                if let prompt = naming { Task { await prompt.apply(prompt.text) } }
                naming = nil
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case let .success(url) = result else {
                if case let .failure(error) = result {
                    Log.ui.error("Dashboard import: no file picked: \(String(describing: error), privacy: .public)")
                }
                return
            }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                Task { await model.importDashboard(data) }
            } catch {
                Log.ui.error("Dashboard import: the file couldn't be read: \(String(describing: error), privacy: .public)")
            }
        }
        .sheet(item: Binding(get: { exportFile.map(ExportItem.init) }, set: { if $0 == nil { exportFile = nil } })) { item in
            ShareLink("Share Dashboard", item: item.url).padding()
                .presentationDetents([.height(120)])
        }
    }

    /// A tab per page; with no dashboard yet, a single screen.
    @ViewBuilder
    private var tabs: some View {
        if let dashboard = model.selected, !dashboard.pages.isEmpty {
            TabView(selection: Binding(get: { min(model.selectedPage, dashboard.pages.count - 1) },
                                       set: { model.selectedPage = $0 })) {
                ForEach(Array(dashboard.pages.enumerated()), id: \.element.id) { index, page in
                    Tab(page.name, systemImage: Self.symbol(forPage: page.name), value: index) {
                        screen { pageGrid(page) }
                    }
                }
            }
        } else {
            screen {
                ContentUnavailableView(connected ? "No dashboards" : "Waiting for the Mac", systemImage: "square.grid.2x2",
                                       description: Text(connected ? "Create one from the menu." : "Dashboards appear once the Mac is connected."))
            }
        }
    }

    /// One tab's screen: its own navigation bar, the header, then the page.
    private func screen<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header()
                    if let notice = model.notice {
                        HStack {
                            Label(notice, systemImage: "info.circle").font(.callout)
                            Spacer()
                            Button("OK") { model.dismissNotice() }
                        }
                        .padding(10)
                        .background(.yellow.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
                    }
                    content()
                }
                .padding()
            }
            .navigationTitle(title)
            .toolbar { toolbar }
        }
    }

    private func pageGrid(_ page: DashboardPage) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let stale = !connected || widgets.isStale(now: context.date)
            VStack(alignment: .leading, spacing: 8) {
                if stale, let age = widgets.secondsSinceUpdate(now: context.date), age > 6 {
                    Text("Updated \(Int(age)) s ago").font(.footnote).foregroundStyle(.secondary)
                }
                SpanGrid(columns: columns, spacing: 12) {
                    ForEach(page.widgets) { entry in
                        card(entry)
                            .layoutValue(key: Span.self, value: span(entry.size))
                    }
                }
                .opacity(stale ? 0.55 : 1)
                if page.widgets.isEmpty {
                    ContentUnavailableView("Empty page", systemImage: "square.dashed",
                                           description: Text("Tap Edit, then Add Widget."))
                }
            }
        }
    }

    /// A tab icon from the page's name; pages are named on the Mac or by the user.
    static func symbol(forPage name: String) -> String {
        let name = name.lowercased()
        if name.contains("activ") || name.contains("monitor") || name.contains("stat") { return "waveform.path.ecg" }
        if name.contains("control") { return "slider.horizontal.3" }
        if name.contains("develop") || name.contains("build") || name.contains("code") { return "hammer" }
        if name.contains("media") || name.contains("music") || name.contains("play") { return "play.circle" }
        if name.contains("auto") { return "gearshape.2" }
        return "square.grid.2x2"
    }

    /// iPad keyboard: previous and next page. Kept out of the toolbar, where
    /// even hidden buttons widened the bar's group.
    private var pageShortcuts: some View {
        ZStack {
            Button("Previous Page") { model.selectedPage = max(0, model.selectedPage - 1) }
                .keyboardShortcut("[", modifiers: .command)
            Button("Next Page") { model.selectedPage = min((model.selected?.pages.count ?? 1) - 1, model.selectedPage + 1) }
                .keyboardShortcut("]", modifiers: .command)
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    struct ExportItem: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var columns: Int { sizeClass == .regular ? 4 : 2 }

    private func span(_ size: WidgetSize) -> Int {
        switch size {
        case .small: 1
        case .medium: 2
        case .large: columns
        }
    }

    @ViewBuilder
    private func card(_ entry: DashboardWidget) -> some View {
        let validated = widgets.widget(kind: entry.kind)
        VStack(spacing: 0) {
            if let validated {
                WidgetCard(widget: validated, source: widgets)
            } else {
                // Not in this Mac's catalog (removed, or from another Mac): kept, never dropped (4.10).
                Label("“\(entry.kind)” needs attention: this Mac doesn't offer it.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.orange)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 16))
            }
            if model.editing {
                HStack(spacing: 18) {
                    Button { Task { await model.moveWidget(entry.id, by: -1) } } label: { Image(systemName: "arrow.left") }
                        .accessibilityLabel("Move earlier")
                    Button { Task { await model.moveWidget(entry.id, by: 1) } } label: { Image(systemName: "arrow.right") }
                        .accessibilityLabel("Move later")
                    Button { Task { await model.resizeWidget(entry.id) } } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .accessibilityLabel("Change size, now \(entry.size.rawValue)")
                    Spacer()
                    Button(role: .destructive) { Task { await model.removeWidget(entry.id) } } label: { Image(systemName: "minus.circle.fill") }
                        .accessibilityLabel("Remove \(validated?.title ?? entry.kind)")
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
    }

    /// Leading: the dashboards menu. Trailing, each group on its own: page
    /// and widget tools (icons), Edit/Done, then the app's More menu.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                ForEach(model.dashboards) { dashboard in
                    Button(dashboard.name) {
                        model.selectedDashboardID = dashboard.id
                        model.selectedPage = 0
                    }
                }
                Divider()
                Button("New Dashboard…") { naming = NamePrompt(title: "New dashboard", text: "") { await model.createDashboard(named: $0) } }
                Button("Rename Dashboard…") { naming = NamePrompt(title: "Rename dashboard", text: model.selected?.name ?? "") { await model.renameDashboard(to: $0) } }
                Button("Duplicate Dashboard") { Task { await model.duplicateDashboard() } }
                Button("Export Dashboard…") { exportFile = writeExport() }
                Button("Import Dashboard…") { importing = true }
                Divider()
                Button("Delete Dashboard", role: .destructive) { Task { await model.deleteDashboard() } }
                    .disabled(model.dashboards.count < 2)
            } label: {
                Label(model.selected?.name ?? "Dashboards", systemImage: "rectangle.stack")
            }
            .disabled(!connected)
        }
        // Pages and widgets: always available, grouped as icons on their own.
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu("Page", systemImage: "doc.on.doc") {
                Button("Add Page…", systemImage: "plus.rectangle.on.rectangle") {
                    naming = NamePrompt(title: "New page", text: "") { await model.addPage(named: $0) }
                }
                Button("Rename Page…", systemImage: "pencil") {
                    naming = NamePrompt(title: "Rename page", text: model.page?.name ?? "") { await model.renamePage(to: $0) }
                }
                Button("Delete Page", systemImage: "trash", role: .destructive) { Task { await model.deletePage() } }
                    .disabled((model.selected?.pages.count ?? 0) < 2)
            }
            .disabled(!connected || model.selected == nil)
            Button("Add Widget", systemImage: "plus") { addingWidget = true }
                .disabled(!connected || model.selected == nil)
        }
        if #available(iOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button(model.editing ? "Done" : "Edit") { model.editing.toggle() }
                .fontWeight(model.editing ? .semibold : .regular)
                .keyboardShortcut("e", modifiers: .command)
                .disabled(!connected || model.selected == nil)
        }
        if #available(iOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) {
            MoreMenu(actions: more)
        }
    }

    private func writeExport() -> URL? {
        guard let data = model.exportSelected() else { return nil }
        let name = (model.selected?.name ?? "Dashboard").replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).macbridge-dashboard.json")
        do {
            try data.write(to: url)
            return url
        } catch {
            Log.ui.error("Dashboard export couldn't be written: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

/// The Mac's catalog, to pick a widget from.
struct AddWidgetSheet: View {
    let widgets: LiveWidgets
    let add: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(widgets.widgets) { widget in
                Button {
                    add(widget.id)
                    dismiss()
                } label: {
                    VStack(alignment: .leading) {
                        Text(widget.title)
                        Text(widget.id).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Add Widget")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// How many columns a child takes in `SpanGrid`.
struct Span: LayoutValueKey {
    static let defaultValue = 1
}

/// Rows of children that span 1…n columns; a child that doesn't fit starts
/// a new row; each row is as tall as its tallest child.
struct SpanGrid: Layout {
    var columns: Int
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        let rows = arrange(width: width, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: bounds.minX + item.x, y: y), anchor: .topLeading,
                                           proposal: ProposedViewSize(width: item.width, height: row.height))
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [(index: Int, x: CGFloat, width: CGFloat)] = []
        var used = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        let columnWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var rows: [Row] = []
        var row = Row()
        for (index, subview) in subviews.enumerated() {
            let span = min(max(subview[Span.self], 1), columns)
            if row.used + span > columns {
                rows.append(row)
                row = Row()
            }
            let x = CGFloat(row.used) * (columnWidth + spacing)
            let itemWidth = CGFloat(span) * columnWidth + CGFloat(span - 1) * spacing
            let height = subview.sizeThatFits(ProposedViewSize(width: itemWidth, height: nil)).height
            row.items.append((index, x, itemWidth))
            row.used += span
            row.height = max(row.height, height)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
