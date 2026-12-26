import BridgeProtocol
import CompanionHost
import CompanionRenderer
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// The Mac's dashboards (FR-09, docs 4.10): one tab per page of the selected
/// dashboard (Activity, Controls, …), each a scrolling grid of widgets laid
/// out in columns (2 on iPhone, 4 on iPad, 1 at the largest text sizes).
///
/// At rest the toolbar has three buttons: Dashboards, Edit and More (S06).
/// In Edit it has the Page menu, Add Widget and Done (S08Edit); cards get a
/// remove button and a resize handle, can be dragged to move and tapped for
/// their options.
struct DashboardView<Header: View>: View {
    let controller: CompanionController
    let connected: Bool
    let title: String
    let more: MoreActions
    /// Status, banners and notices, shown at the top of every tab.
    @ViewBuilder let header: () -> Header
    @State private var addingWidget = false
    @State private var naming: NamePrompt?
    @State private var importing = false
    @State private var optionsFor: DashboardWidget?
    @State private var confirmingPageDelete = false
    @State private var confirmingDashboardDelete = false

    private var model: DashboardsModel { controller.dashboards }
    private var widgets: LiveWidgets { controller.widgets }

    /// A name to type: New or Rename, for a dashboard or a page.
    struct NamePrompt: Identifiable {
        let id = UUID()
        let title: LocalizedStringKey
        let action: LocalizedStringKey
        var text: String
        let apply: (String) async -> Void
    }

    var body: some View {
        tabs
            .background { shortcuts }
            .sheet(isPresented: $addingWidget) {
                AddWidgetSheet(model: model, widgets: widgets)
            }
            .sheet(item: $optionsFor) { entry in
                if let widget = widgets.widget(kind: entry.kind) {
                    WidgetOptionsSheet(entry: entry, widget: widget, source: widgets) { values in
                        Task { await model.setConfiguration(widgetID: entry.id, values: values) }
                    }
                }
            }
            .alert(naming?.title ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
                TextField("Name", text: Binding(get: { naming?.text ?? "" }, set: { naming?.text = $0 }))
                Button("Cancel", role: .cancel) { naming = nil }
                Button(naming?.action ?? "Save") {
                    if let prompt = naming {
                        let name = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty { Task { await prompt.apply(name) } }
                    }
                    naming = nil
                }
            }
            .confirmationDialog(pageDeleteTitle, isPresented: $confirmingPageDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await model.deletePage() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                pageDeleteMessage
            }
            .confirmationDialog(dashboardDeleteTitle, isPresented: $confirmingDashboardDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await model.deleteDashboard() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                if model.dashboards.count > 1 {
                    Text("Its pages and widgets are removed from this device.")
                } else {
                    Text("This is your only dashboard. MacBridge starts a new, empty one.")
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                importFile(result)
            }
            .onChange(of: connected) { _, connected in
                // Edits need the Mac; leave Edit when it goes away (S09 "Connect to edit").
                if !connected, model.editing {
                    Log.ui.info("Edit mode ended: the Mac disconnected")
                    model.editing = false
                }
            }
            // `$config` bindings subscribe with each placed widget's options.
            .onChange(of: placedWidgets, initial: true) { _, placed in
                widgets.placedWidgets = placed
            }
    }

    /// Every widget on the selected dashboard, all pages.
    private var placedWidgets: [DashboardWidget] {
        model.selected?.pages.flatMap(\.widgets) ?? []
    }

    // MARK: - Pages

    /// A tab per page; with no dashboard yet, a single screen.
    @ViewBuilder
    private var tabs: some View {
        if let dashboard = model.selected, !dashboard.pages.isEmpty {
            TabView(selection: Binding(get: { min(model.selectedPage, dashboard.pages.count - 1) },
                                       set: { model.selectedPage = $0 })) {
                ForEach(Array(dashboard.pages.enumerated()), id: \.element.id) { index, page in
                    Tab(page.name, systemImage: Self.symbol(forPage: page.name), value: index) {
                        screen {
                            DashboardGrid(page: page, model: model, widgets: widgets, macName: title, connected: connected,
                                          openOptions: { optionsFor = $0 }, addWidget: startAdding)
                        }
                    }
                }
            }
        } else {
            screen {
                ContentUnavailableView(connected ? "No dashboards" : "Waiting for the Mac", systemImage: "square.grid.2x2",
                                       description: Text(connected ? "Create one from the Dashboards menu." : "Dashboards appear once the Mac is connected."))
            }
        }
    }

    /// One tab's screen: its own navigation bar, the header, then the page.
    private func screen<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header()
                    content()
                }
                .padding()
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(title)
            .toolbar { toolbar }
        }
    }

    /// A tab icon from the page's name; pages are named on the Mac or by the user.
    static func symbol(forPage name: String) -> String {
        let name = name.lowercased()
        if name.contains("activ") || name.contains("monitor") || name.contains("stat") || name.contains("load") { return "waveform.path.ecg" }
        if name.contains("control") { return "slider.horizontal.3" }
        if name.contains("develop") || name.contains("build") || name.contains("code") { return "hammer" }
        if name.contains("media") || name.contains("music") || name.contains("play") { return "play.circle" }
        if name.contains("auto") { return "gearshape.2" }
        return "square.grid.2x2"
    }

    /// Keyboard: Add Widget (⇧⌘A), previous and next page (⌘[ ⌘]). Kept out
    /// of the toolbar, where even hidden buttons widened the bar's group.
    private var shortcuts: some View {
        ZStack {
            Button("Add Widget") { startAdding() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Previous Page") { model.selectedPage = max(0, model.selectedPage - 1) }
                .keyboardShortcut("[", modifiers: .command)
            Button("Next Page") { model.selectedPage = min((model.selected?.pages.count ?? 1) - 1, model.selectedPage + 1) }
                .keyboardShortcut("]", modifiers: .command)
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Toolbar

    /// At rest: Dashboards (leading), Edit and More. In Edit: Page (leading),
    /// Add Widget and Done, the one prominent button (S08Edit).
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if model.editing {
            ToolbarItem(placement: .topBarLeading) { pageMenu }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Widget", systemImage: "plus") { addingWidget = true }
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) { doneButton }
        } else {
            ToolbarItem(placement: .topBarLeading) { dashboardsMenu }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { startEditing() }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(model.selected == nil)
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                MoreMenu(actions: more)
                    .badge(unreadAlerts)
            }
        }
    }

    @ViewBuilder
    private var doneButton: some View {
        let done = Button("Done") {
            withAnimation(.snappy) { model.editing = false }
        }
        .fontWeight(.semibold)
        .keyboardShortcut("e", modifiers: .command)
        if #available(iOS 26.0, *) {
            done.buttonStyle(.glassProminent)
        } else {
            done.buttonStyle(.borderedProminent)
        }
    }

    /// Switch with a Picker, then the dashboard's actions (S08Dashboards).
    private var dashboardsMenu: some View {
        Menu {
            Picker("Dashboard", selection: Binding(get: { model.selected?.id ?? UUID() },
                                                   set: { model.selectDashboard($0) })) {
                ForEach(model.dashboards) { dashboard in
                    Text(dashboard.name).tag(dashboard.id)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("New Dashboard", systemImage: "plus") {
                whenConnected {
                    naming = NamePrompt(title: "New Dashboard", action: "Create",
                                        text: String(localized: "Dashboard \(model.dashboards.count + 1)")) {
                        await model.createDashboard(named: $0)
                    }
                }
            }
            Button("Rename", systemImage: "pencil") {
                whenConnected {
                    naming = NamePrompt(title: "Rename Dashboard", action: "Rename", text: model.selected?.name ?? "") {
                        await model.renameDashboard(to: $0)
                    }
                }
            }
            .disabled(model.selected == nil)
            Button("Duplicate", systemImage: "plus.square.on.square") {
                whenConnected { Task { await model.duplicateDashboard() } }
            }
            .disabled(model.selected == nil)
            if let file = exportFile {
                ShareLink(item: file, preview: SharePreview(file.name)) {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
            }
            Button("Import", systemImage: "square.and.arrow.down") {
                whenConnected { importing = true }
            }
            Divider()
            Button("Delete Dashboard", systemImage: "trash", role: .destructive) {
                whenConnected { confirmingDashboardDelete = true }
            }
            .disabled(model.selected == nil)
        } label: {
            Label("Dashboards", systemImage: "rectangle.stack")
        }
    }

    /// The current page's actions, in Edit (S08PageMenu).
    private var pageMenu: some View {
        let count = model.selected?.pages.count ?? 0
        let index = min(model.selectedPage, max(count - 1, 0))
        return Menu {
            Button("Rename Page", systemImage: "pencil") {
                naming = NamePrompt(title: "Rename Page", action: "Rename", text: model.page?.name ?? "") {
                    await model.renamePage(to: $0)
                }
            }
            Button("New Page", systemImage: "plus.rectangle.on.rectangle") {
                naming = NamePrompt(title: "New Page", action: "Create", text: String(localized: "Page \(count + 1)")) {
                    await model.addPage(named: $0)
                }
            }
            .disabled(!model.dashboardHasRoom)
            Button("Move Page Earlier", systemImage: "arrow.left") { Task { await model.movePage(by: -1) } }
                .disabled(index == 0)
            Button("Move Page Later", systemImage: "arrow.right") { Task { await model.movePage(by: 1) } }
                .disabled(index >= count - 1)
            Divider()
            Button("Delete Page", systemImage: "trash", role: .destructive) { confirmingPageDelete = true }
        } label: {
            Label("Page", systemImage: "rectangle.grid.1x2")
        }
        .disabled(model.selected == nil)
    }

    // MARK: - Actions

    private func startEditing() {
        guard connected else { return model.refuseWhileOffline() }
        Log.ui.info("Edit mode started")
        withAnimation(.snappy) { model.editing = true }
    }

    /// Edit, then Add Widget: the empty page's button and ⇧⌘A (S08Empty).
    private func startAdding() {
        guard connected else { return model.refuseWhileOffline() }
        guard model.selected != nil else { return }
        if !model.editing { withAnimation(.snappy) { model.editing = true } }
        addingWidget = true
    }

    /// Dashboard actions need the Mac; switching and Export don't.
    private func whenConnected(_ action: () -> Void) {
        if connected { action() } else { model.refuseWhileOffline() }
    }

    /// Alerts not yet read on this device: the badge on More (S06Activity).
    private var unreadAlerts: Int {
        let state = AlertReadState.shared
        return controller.automations.alerts.filter { !state.read.contains($0.id) && !state.deleted.contains($0.id) }.count
    }

    private var pageDeleteTitle: Text {
        Text("Delete “\(model.page?.name ?? "")”?")
    }

    private var pageDeleteMessage: Text {
        if (model.selected?.pages.count ?? 0) > 1 {
            Text("Its ^[\(model.page?.widgets.count ?? 0) widgets](inflect: true) are removed from this dashboard.")
        } else {
            Text("This is the only page. An empty one takes its place.")
        }
    }

    private var dashboardDeleteTitle: Text {
        Text("Delete “\(model.selected?.name ?? "")”?")
    }

    private var exportFile: DashboardFile? {
        guard let data = model.exportSelected() else { return nil }
        let name = (model.selected?.name ?? "Dashboard").replacingOccurrences(of: "/", with: "-")
        return DashboardFile(name: name, data: data)
    }

    private func importFile(_ result: Result<URL, any Error>) {
        let url: URL
        switch result {
        case let .success(picked): url = picked
        case let .failure(error):
            Log.ui.error("Dashboard import: no file picked: \(String(describing: error), privacy: .public)")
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
}

/// The selected dashboard as a file to share (Export, S08Dashboards): no
/// keys or addresses, only names, pages and widgets.
struct DashboardFile: Transferable {
    let name: String
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { $0.data }
            .suggestedFileName { "\($0.name).macbridge-dashboard.json" }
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
        let columns = max(columns, 1)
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
