import BridgeDesign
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
/// At rest the toolbar has Edit on the leading side, the connection status
/// in the middle (`.principal`, S06Activity) and Dashboards and More on the
/// trailing side. At the largest text sizes, where bar text doesn't grow,
/// the status sits on the page and becomes the navigation subtitle once it
/// scrolls away (iOS 26).
/// In Edit it has the Page menu, Add Widget and Done (S08Edit); cards get a
/// remove button and a resize handle, can be dragged to move and tapped for
/// their options.
///
/// On iPad from 600 pt wide (P19, P20Windows) the tabs are a `sidebarAdaptable`
/// tab view: top tabs, or a sidebar with the pages, then Automations, Alerts
/// and Settings, so there is no More button. Narrower windows get the
/// iPhone layout. The Dashboard menu (⌘E, ⇧⌘A, ⌘[ ⌘], ⌘1–⌘9, ⌃⌘S) acts on
/// this view through `DashboardCommandActions`.
struct DashboardView<Header: View, SidebarHeader: View>: View {
    let controller: CompanionController
    let connected: Bool
    let title: String
    /// "Connected · USB" and so on: the navigation bar's status.
    let chip: StatusChip.State
    let more: MoreActions
    /// Status, banners and notices, shown at the top of every tab.
    @ViewBuilder let header: () -> Header
    /// The Mac's name and status, at the top of the iPad sidebar (P19Activity).
    @ViewBuilder let sidebarHeader: () -> SidebarHeader
    @Environment(AlertReadState.self) private var readState
    @State private var addingWidget = false
    @State private var naming: NamePrompt?
    /// New Page or Edit Page (design S23).
    @State private var pageEditor: PageEditorRequest?
    @State private var importing = false
    @State private var optionsFor: DashboardWidget?
    @State private var confirmingPageDelete = false
    @State private var confirmingDashboardDelete = false
    /// Automations, Alerts or Settings in the sidebar; nil while a page shows.
    @State private var otherTab: DashboardTab?
    @State private var sidebar = SidebarBridge()
    @State private var sidebarShown = false
    @State private var layout: DashboardLayout = .compact
    /// A card's resize handle is held: the page stops scrolling.
    @State private var resizing = false
    @Environment(\.dynamicTypeSize) private var typeSize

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

    /// The page sheet to show: for a new page, or the current one.
    struct PageEditorRequest: Identifiable {
        let id = UUID()
        let mode: PageEditorSheet.Mode
        let name: String
        let symbol: String
    }

    /// A tab of the iPad tab view: a page, or one of the app's screens.
    enum DashboardTab: Hashable {
        case page(Int)
        case automations, alerts, settings
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing
            arranged(DashboardLayout(width: width))
        }
            .focusedSceneValue(\.dashboardCommands, commandActions)
            .sheet(isPresented: $addingWidget) {
                AddWidgetSheet(model: model, widgets: widgets)
            }
            .sheet(item: $pageEditor) { request in
                PageEditorSheet(mode: request.mode, name: request.name, symbol: request.symbol) { name, symbol in
                    Task {
                        if case .new = request.mode {
                            await model.addPage(named: name, symbol: symbol)
                        } else {
                            await model.updatePage(name: name, symbol: symbol)
                        }
                    }
                }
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
            // Alerts, not confirmation dialogs: from a toolbar menu a dialog
            // shows as a popover pointing at the whole screen on iPad.
            .alert(pageDeleteTitle, isPresented: $confirmingPageDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Page", role: .destructive) { Task { await model.deletePage() } }
            } message: {
                pageDeleteMessage
            }
            .alert(dashboardDeleteTitle, isPresented: $confirmingDashboardDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Dashboard", role: .destructive) { Task { await model.deleteDashboard() } }
            } message: {
                if model.dashboards.count > 1 {
                    Text("Its pages and widgets are removed on every device paired with this Mac.")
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
    }

    // MARK: - Layout (P19, P20Windows)

    /// The sidebar tab view on iPad from 600 pt; otherwise the iPhone's tabs.
    /// iPhone has no sidebar, so a wide iPhone keeps its tab bar and More.
    @ViewBuilder
    private func arranged(_ layout: DashboardLayout) -> some View {
        Group {
            if !layout.isCompact, UIDevice.current.userInterfaceIdiom == .pad {
                sidebarTabs(wide: layout == .wide)
                    .environment(\.horizontalSizeClass, .regular)
            } else if layout.isCompact, UIDevice.current.userInterfaceIdiom == .pad {
                // A narrow Stage Manager window: the bottom tab bar, as on iPhone.
                pageTabs
                    .environment(\.horizontalSizeClass, .compact)
            } else {
                pageTabs
            }
        }
        .environment(\.dashboardLayout, layout)
        .onChange(of: layout, initial: true) { old, new in
            if self.layout != new { self.layout = new }
            guard old != new else { return }
            Log.ui.info("Dashboard layout: \(String(describing: new), privacy: .public)")
            // Under 1000 pt the sidebar doesn't stay open (P20Windows).
            if old == .wide, new == .regular { sidebar.setHidden(true) }
        }
    }

    /// iPhone and narrow windows: a tab per page; with no dashboard yet, a single screen.
    @ViewBuilder
    private var pageTabs: some View {
        if let dashboard = model.selected, !dashboard.pages.isEmpty {
            TabView(selection: Binding(get: { min(model.selectedPage, dashboard.pages.count - 1) },
                                       set: { select(page: $0) })) {
                ForEach(Array(dashboard.pages.enumerated()), id: \.element.id) { index, page in
                    Tab(page.name, systemImage: Self.symbol(for: page), value: index) {
                        pageScreen(page, sidebar: false)
                    }
                }
            }
        } else {
            noDashboard(sidebar: false)
        }
    }

    /// iPad from 600 pt: under the dashboard's name its pages, then
    /// Automations, Alerts (with the unread count) and Settings, which only
    /// the sidebar lists (P19Activity); top tabs show the pages (P19Portrait).
    /// The pages aren't in a `TabSection`: the top tab bar would show the
    /// section as one tab instead of the pages.
    @ViewBuilder
    private func sidebarTabs(wide: Bool) -> some View {
        if let dashboard = model.selected, !dashboard.pages.isEmpty {
            TabView(selection: sidebarSelection(pageCount: dashboard.pages.count)) {
                ForEach(Array(dashboard.pages.enumerated()), id: \.element.id) { index, page in
                    Tab(page.name, systemImage: Self.symbol(for: page), value: DashboardTab.page(index)) {
                        pageScreen(page, sidebar: true)
                    }
                }
                Tab("Automations", systemImage: "gearshape.2", value: DashboardTab.automations) {
                    AutomationsScreen(model: controller.automations)
                        .environment(\.isTabRoot, true)
                        .background { SidebarProbe(bridge: sidebar) }
                }
                .tabPlacement(.sidebarOnly)
                Tab("Alerts", systemImage: "bell", value: DashboardTab.alerts) {
                    AlertsScreen(model: controller.automations)
                        .environment(\.isTabRoot, true)
                        .background { SidebarProbe(bridge: sidebar) }
                }
                .badge(unreadAlerts)
                .tabPlacement(.sidebarOnly)
                Tab("Settings", systemImage: "gearshape", value: DashboardTab.settings) {
                    settingsTab
                }
                .tabPlacement(.sidebarOnly)
            }
            .tabViewStyle(.sidebarAdaptable)
            .defaultAdaptableTabBarPlacement(wide ? .sidebar : .tabBar)
            .tabViewSidebarHeader {
                VStack(alignment: .leading, spacing: Theme.Spacing.margin) {
                    sidebarHeader()
                    Text(dashboard.name)
                        .font(.title3.bold())
                        .foregroundStyle(Theme.label)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        } else {
            noDashboard(sidebar: true)
        }
    }

    private func sidebarSelection(pageCount: Int) -> Binding<DashboardTab> {
        Binding(get: { otherTab ?? .page(min(model.selectedPage, pageCount - 1)) },
                set: { tab in
                    if case let .page(index) = tab { select(page: index) } else { otherTab = tab }
                })
    }

    /// Settings as a tab: the same form, at a readable width of 640 pt (P22Settings).
    private var settingsTab: some View {
        SettingsView(controller: controller)
            .environment(\.isTabRoot, true)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .background(Theme.background.ignoresSafeArea())
            .background { SidebarProbe(bridge: sidebar) }
    }

    private func pageScreen(_ page: DashboardPage, sidebar: Bool) -> some View {
        screen(pageName: page.name, sidebar: sidebar) {
            DashboardGrid(page: page, model: model, widgets: widgets, macName: title, connected: connected,
                          openOptions: { optionsFor = $0 }, addWidget: startAdding, scrollLocked: $resizing)
        }
    }

    private func noDashboard(sidebar: Bool) -> some View {
        screen(pageName: title, sidebar: sidebar) {
            ContentUnavailableView(connected ? "No dashboards" : "Waiting for the Mac", systemImage: "square.grid.2x2",
                                   description: Text(connected ? "Create one from the Dashboards menu." : "Dashboards appear once the Mac is connected."))
        }
    }

    /// One tab's screen: its own navigation bar, the header, then the page.
    /// In the sidebar tab view there is no More button: its screens are tabs.
    private func screen<Content: View>(pageName: String, sidebar inSidebar: Bool,
                                       @ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.margin) {
                    header()
                    content()
                }
                .padding()
            }
            .scrollDisabled(resizing)
            .modifier(StatusSubtitle(status: typeSize.isAccessibilitySize ? StatusChip.text(chip) : ""))
            .background(Theme.background.ignoresSafeArea())
            .modifier(DashboardTitle(macName: title, pageName: inSidebar ? pageName : title,
                                     sidebarShown: { if inSidebar { sidebarShown = $0 } }))
            .toolbar { toolbar(showsMore: !inSidebar, showsStatus: !(inSidebar && sidebarShown)) }
        }
        .background {
            if inSidebar { SidebarProbe(bridge: sidebar) }
        }
    }

    /// The page's chosen icon, else one guessed from its name.
    static func symbol(for page: DashboardPage) -> String {
        page.symbol ?? symbol(forPage: page.name)
    }

    /// A tab icon from the page's name, for pages saved without an icon.
    static func symbol(forPage name: String) -> String {
        let name = name.lowercased()
        if name.contains("activ") || name.contains("monitor") || name.contains("stat") || name.contains("load") { return "waveform.path.ecg" }
        if name.contains("control") { return "slider.horizontal.3" }
        if name.contains("develop") || name.contains("build") || name.contains("code") { return "hammer" }
        if name.contains("media") || name.contains("music") || name.contains("play") { return "play.circle" }
        if name.contains("auto") { return "gearshape.2" }
        return "square.grid.2x2"
    }

    // MARK: - Keyboard (P19Menu)

    /// The Dashboard menu's view of this window; the shortcuts live there
    /// (`DashboardCommands`), not on the toolbar's buttons.
    private var commandActions: DashboardCommandActions {
        let sidebarLayout = !layout.isCompact && UIDevice.current.userInterfaceIdiom == .pad
        return DashboardCommandActions(
            editing: model.editing,
            pages: model.selected?.pages.map(\.name) ?? [],
            selectedPage: otherTab == nil ? model.selectedPage : nil,
            sidebarShown: sidebarLayout && model.selected != nil ? sidebarShown : nil,
            toggleEditing: {
                if model.editing {
                    withAnimation(.snappy) { model.editing = false }
                } else {
                    startEditing()
                }
            },
            addWidget: startAdding,
            selectPage: { select(page: $0) },
            toggleSidebar: { sidebar.setHidden(sidebarShown) })
    }

    private func select(page index: Int) {
        otherTab = nil
        model.selectedPage = index
    }

    // MARK: - Toolbar

    /// At rest: Dashboards (leading), Edit and More. In Edit: Page (leading),
    /// Add Widget and Done, the one prominent button (S08Edit).
    /// Every item can be held for the large-content viewer at the largest
    /// text sizes, where bar text doesn't grow (S20ActivityAX).
    @ToolbarContentBuilder
    private func toolbar(showsMore: Bool, showsStatus: Bool) -> some ToolbarContent {
        if model.editing {
            ToolbarItem(placement: .topBarLeading) { pageMenu.accessibilityShowsLargeContentViewer() }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Widget", systemImage: "plus") { addingWidget = true }
                    .accessibilityShowsLargeContentViewer()
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) { doneButton.accessibilityShowsLargeContentViewer() }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button("Edit") { startEditing() }
                    .disabled(model.selected == nil)
                    .accessibilityShowsLargeContentViewer()
            }
            // The sidebar shows it under the Mac's name; at the largest text
            // sizes it is on the page.
            if showsStatus, !typeSize.isAccessibilitySize {
                ToolbarItem(placement: .principal) {
                    StatusChip(state: chip)
                        .accessibilityShowsLargeContentViewer()
                }
            }
            // Dashboards and More share one group on the trailing side.
            ToolbarItem(placement: .topBarTrailing) { dashboardsMenu.accessibilityShowsLargeContentViewer() }
            if showsMore {
                ToolbarItem(placement: .topBarTrailing) {
                    MoreMenu(actions: more)
                        .badge(unreadAlerts)
                        .accessibilityShowsLargeContentViewer()
                }
            }
        }
    }

    @ViewBuilder
    private var doneButton: some View {
        let done = Button("Done") {
            withAnimation(.snappy) { model.editing = false }
        }
        .fontWeight(.semibold)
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
            Button(role: .destructive) {
                whenConnected { confirmingDashboardDelete = true }
            } label: {
                DestructiveLabel(title: "Delete Dashboard")
            }
            .tint(.red)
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
            Button("Edit Page", systemImage: "pencil") {
                whenConnected {
                    guard let page = model.page else { return }
                    pageEditor = PageEditorRequest(mode: .edit, name: page.name, symbol: Self.symbol(for: page))
                }
            }
            Button {
                whenConnected {
                    pageEditor = PageEditorRequest(mode: .new(number: count + 1), name: String(localized: "Page \(count + 1)"),
                                                   symbol: DashboardsModel.defaultPageSymbol)
                }
            } label: {
                Label("New Page", systemImage: "plus.rectangle.on.rectangle")
                if !model.dashboardHasRoom {
                    // The reason it's dimmed (S23Four).
                    Text("\(count) of \(DashboardsModel.maxPages) pages used")
                }
            }
            .disabled(!model.dashboardHasRoom)
            Button("Move Page Earlier", systemImage: "arrow.left") { Task { await model.movePage(by: -1) } }
                .disabled(index == 0)
            Button("Move Page Later", systemImage: "arrow.right") { Task { await model.movePage(by: 1) } }
                .disabled(index >= count - 1)
            Divider()
            Button(role: .destructive) { confirmingPageDelete = true } label: {
                DestructiveLabel(title: "Delete Page")
            }
            .tint(.red)
        } label: {
            Label("Page", systemImage: "rectangle.grid.1x2")
        }
        .disabled(model.selected == nil)
    }

    // MARK: - Actions

    private func startEditing() {
        guard connected else { return model.refuseWhileOffline() }
        guard model.selected != nil else { return }
        Log.ui.info("Edit mode started")
        otherTab = nil
        withAnimation(.snappy) { model.editing = true }
    }

    /// Edit, then Add Widget: the empty page's button and ⇧⌘A (S08Empty).
    private func startAdding() {
        guard connected else { return model.refuseWhileOffline() }
        guard model.selected != nil else { return }
        otherTab = nil
        if !model.editing { withAnimation(.snappy) { model.editing = true } }
        addingWidget = true
    }

    /// Dashboard actions need the Mac; switching and Export don't.
    private func whenConnected(_ action: () -> Void) {
        if connected { action() } else { model.refuseWhileOffline() }
    }

    /// Alerts not yet read on this device: the badge on More (S06Activity).
    private var unreadAlerts: Int {
        controller.automations.alerts.filter { !readState.read.contains($0.id) && !readState.deleted.contains($0.id) }.count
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
///
/// `spans` gives each child's columns in order. A child's `Span` layout value
/// is only a fallback: on iOS 27 `.reorderable()` wraps each card, so the
/// value never reached the grid and every card was one column wide.
struct SpanGrid: Layout {
    var columns: Int
    var spacing: CGFloat
    var spans: [Int] = []

    /// The rows measured last. SwiftUI measures and then places with the same
    /// width; measuring every card again would double the work. A changed
    /// card makes a new cache (`updateCache` calls `makeCache`).
    struct Cache {
        fileprivate var key: Key?
        fileprivate var rows: [Row] = []
    }

    fileprivate struct Key: Equatable {
        var width: CGFloat
        var columns: Int
        var spacing: CGFloat
        var spans: [Int]
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? 360
        let rows = rows(width: width, subviews: subviews, cache: &cache)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews, cache: &cache) {
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: bounds.minX + item.x, y: y), anchor: .topLeading,
                                           proposal: ProposedViewSize(width: item.width, height: row.height))
            }
            y += row.height + spacing
        }
    }

    private func rows(width: CGFloat, subviews: Subviews, cache: inout Cache) -> [Row] {
        let key = Key(width: width, columns: columns, spacing: spacing, spans: spans)
        if cache.key != key {
            cache.rows = arrange(width: width, subviews: subviews)
            cache.key = key
        }
        return cache.rows
    }

    fileprivate struct Row {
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
            let span = min(max(spans.indices.contains(index) ? spans[index] : subview[Span.self], 1), columns)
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

/// A red trash label for menus: the app colour tints menu icons, so a
/// destructive item's icon is set red explicitly.
private struct DestructiveLabel: View {
    let title: LocalizedStringKey

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: "trash").foregroundStyle(.red)
        }
        .foregroundStyle(.red)
    }
}

/// Shows the connection status as the navigation subtitle once the status
/// chip at the top of the page has scrolled away (iOS 26).
private struct StatusSubtitle: ViewModifier {
    let status: String
    @State private var scrolled = false

    func body(content: Content) -> some View {
        let tracked = content.onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top > 30
        } action: { _, past in
            scrolled = past
        }
        if #available(iOS 26.0, *) {
            tracked.navigationSubtitle(scrolled ? status : "")
        } else {
            tracked
        }
    }
}
