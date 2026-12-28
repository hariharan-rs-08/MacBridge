import BridgeProtocol
import CompanionRenderer
import CompanionSession
import CompanionStore
import Foundation
import Observation

/// The paired Mac's dashboards (docs 4.10, FR-09): followed live from
/// `dashboards.list`, cached for offline display, edited with revision
/// checks so two devices never overwrite each other silently.
@MainActor
@Observable
public final class DashboardsModel {
    public private(set) var dashboards: [Dashboard] = [] { didSet { reportPlacedWidgets() } }
    public var selectedDashboardID: UUID? { didSet { reportPlacedWidgets() } }
    public var selectedPage = 0
    public var editing = false
    /// Shown after a conflict or a refused save.
    public private(set) var notice: String?

    /// False until the dashboards came from the Mac or the cache.
    private var loaded = false { didSet { reportPlacedWidgets() } }
    /// Called when the widgets on the selected dashboard change; nil while
    /// the dashboards aren't known (`LiveWidgets.placedWidgets`).
    @ObservationIgnored var onPlacedWidgets: (([DashboardWidget]?) -> Void)?

    /// Every widget on the selected dashboard, all pages.
    var placedWidgets: [DashboardWidget]? { loaded ? selected?.pages.flatMap(\.widgets) ?? [] : nil }

    private func reportPlacedWidgets() { onPlacedWidgets?(placedWidgets) }

    private let cache: CompanionCache
    private var agentID: UUID?
    private var session: CompanionSession?
    private var listTask: Task<Void, Never>?

    public init(cache: CompanionCache = CompanionCache()) {
        self.cache = cache
    }

    public var selected: Dashboard? {
        dashboards.first { $0.id == selectedDashboardID } ?? dashboards.first
    }

    public var page: DashboardPage? {
        guard let selected, !selected.pages.isEmpty else { return nil }
        return selected.pages[min(selectedPage, selected.pages.count - 1)]
    }

    /// Shows the cached dashboards for a Mac before the connection is up.
    public func showCached(_ entry: CompanionCache.Entry?, for agentID: UUID) {
        self.agentID = agentID
        if dashboards.isEmpty, let entry {
            Log.dashboards.info("Showing \(entry.dashboards.count, privacy: .public) cached dashboard(s)")
            dashboards = entry.dashboards
            loaded = !entry.dashboards.isEmpty
        }
    }

    public func connected(to session: CompanionSession, agentID: UUID) {
        guard self.session !== session else { return }
        self.session = session
        self.agentID = agentID
        listTask?.cancel()
        Log.dashboards.info("Following dashboards.list")
        listTask = Task { [weak self] in
            for await message in await session.subscribe(.dashboardsList, Empty()) {
                guard !Task.isCancelled else { return }      // another Mac's list now
                guard let list = message.body(as: DashboardList.self) else { continue }
                self?.received(list.dashboards)
            }
        }
    }

    public func reset() {
        listTask?.cancel()
        listTask = nil
        session = nil
        if let agentID { cache.remove(agentID) }
        agentID = nil
        loaded = false
        dashboards = []
        selectedDashboardID = nil
        selectedPage = 0
        editing = false
    }

    func received(_ list: [Dashboard]) {
        Log.dashboards.debug("Received \(list.count, privacy: .public) dashboard(s)")
        dashboards = list
        loaded = true
        if let agentID { cache.update(agentID) { $0.dashboards = list } }
    }

    public func dismissNotice() { notice = nil }

    // MARK: - Editing (FR-09)

    static var connectNotice: String { String(localized: "Connect to the Mac to change dashboards.", bundle: .module) }
    static var fullPageNotice: String { String(localized: "A page holds at most 30 widgets.", bundle: .module) }
    static var fullDashboardNotice: String { String(localized: "A dashboard has at most 4 pages. Delete a page to make room.", bundle: .module) }
    /// Pages a dashboard may have from this device: all of them fit in the
    /// tab bar (design S23Four). The Mac accepts up to `Dashboard.maxPages`,
    /// so older dashboards with more still save.
    public static let maxPages = 4
    /// Page names typed in the page sheet (design PageEditor).
    public static let maxPageNameLength = 20
    /// A new page's icon (Grid).
    public static let defaultPageSymbol = "square.grid.2x2"

    /// Edit or a dashboard action was tried while the Mac isn't connected (S09).
    public func refuseWhileOffline() {
        Log.dashboards.info("Dashboard change refused: not connected")
        notice = Self.connectNotice
    }

    public func selectDashboard(_ id: UUID) {
        Log.dashboards.info("Dashboard \(id, privacy: .public) selected")
        selectedDashboardID = id
        selectedPage = 0
        editing = false
    }

    /// True when the current page has room for another widget.
    public var pageHasRoom: Bool { (page?.widgets.count ?? 0) < Dashboard.maxWidgetsPerPage }

    /// True when the dashboard has room for another page.
    public var dashboardHasRoom: Bool { (selected?.pages.count ?? 0) < Self.maxPages }

    /// Adds a widget at the end of the current page, at `size` (the widget's
    /// first offered size, design S08AddWidget).
    public func addWidget(kind: String, size: WidgetSize = .medium) async {
        guard pageHasRoom else {
            Log.dashboards.info("Add widget refused: the page is full")
            notice = Self.fullPageNotice
            return
        }
        Log.dashboards.info("Adding widget \(kind, privacy: .public) (\(size.rawValue, privacy: .public))")
        await edit { dashboard, page in
            dashboard.pages[page].widgets.append(DashboardWidget(kind: kind, size: size))
        }
    }

    public func removeWidget(_ id: UUID) async {
        await edit { dashboard, _ in Self.updateWidget(id, in: &dashboard, { _ in }, remove: true) }
    }

    /// Moves a widget earlier (-1) or later (+1) on its page.
    public func moveWidget(_ id: UUID, by offset: Int) async {
        await edit { dashboard, page in
            guard let index = dashboard.pages[page].widgets.firstIndex(where: { $0.id == id }) else { return }
            Self.move(id, to: index + offset, in: &dashboard.pages[page].widgets)
        }
    }

    /// Moves a widget to `index` of its page (drag to move, S08Drag).
    public func moveWidget(_ id: UUID, to index: Int) async {
        await edit { dashboard, page in Self.move(id, to: index, in: &dashboard.pages[page].widgets) }
    }

    /// Moves a widget in front of `target`, or to the end when `target` is nil.
    public func moveWidget(_ id: UUID, before target: UUID?) async {
        await edit { dashboard, page in Self.move(id, before: target, in: &dashboard.pages[page].widgets) }
    }

    /// Cycles small, medium, large (kept for older callers; the handle uses `setSize`).
    public func resizeWidget(_ id: UUID) async {
        await edit { dashboard, _ in Self.updateWidget(id, in: &dashboard) { $0.size = $0.size.next } }
    }

    /// The size the resize handle settled on (S08Resize).
    public func setSize(_ id: UUID, to size: WidgetSize) async {
        await edit { dashboard, _ in Self.updateWidget(id, in: &dashboard) { $0.size = size } }
    }

    /// One option of a placed widget (S08Options).
    public func setConfiguration(widgetID: UUID, key: String, value: ParamValue) async {
        await edit { dashboard, _ in Self.updateWidget(widgetID, in: &dashboard) { $0.configuration[key] = value } }
    }

    /// All options of a placed widget at once, as the options sheet closes.
    public func setConfiguration(widgetID: UUID, values: [String: ParamValue]) async {
        await edit { dashboard, _ in
            Self.updateWidget(widgetID, in: &dashboard) { widget in
                for (key, value) in values { widget.configuration[key] = value }
            }
        }
    }

    /// Adds a page with its name and icon (design S23NewPage) and shows it.
    public func addPage(named name: String, symbol: String? = nil) async {
        guard dashboardHasRoom else {
            Log.dashboards.info("Add page refused: the dashboard is full")
            notice = Self.fullDashboardNotice
            return
        }
        let symbol = symbol.flatMap { DashboardPage.isSymbolName($0) ? $0 : nil }
        Log.dashboards.info("Adding a page with icon \(symbol ?? "none", privacy: .public)")
        await edit({ dashboard, _ in dashboard.pages.append(DashboardPage(name: Self.clean(name, or: "Page"), symbol: symbol)) },
                   then: { if let selected { selectedPage = selected.pages.count - 1 } })
    }

    /// Changes the current page's name and icon (design S23Edit).
    public func updatePage(name: String, symbol: String?) async {
        let symbol = symbol.flatMap { DashboardPage.isSymbolName($0) ? $0 : nil }
        Log.dashboards.info("Changing the page's name and icon (\(symbol ?? "none", privacy: .public))")
        await edit { dashboard, page in
            dashboard.pages[page].name = Self.clean(name, or: dashboard.pages[page].name)
            if let symbol { dashboard.pages[page].symbol = symbol }
        }
    }

    public func renamePage(to name: String) async {
        await edit { dashboard, page in dashboard.pages[page].name = Self.clean(name, or: dashboard.pages[page].name) }
    }

    /// Moves the current page earlier (-1) or later (+1); it stays selected.
    public func movePage(by offset: Int) async {
        guard let selected, !selected.pages.isEmpty else { return }
        let from = min(selectedPage, selected.pages.count - 1)
        let to = from + offset
        guard selected.pages.indices.contains(to), to != from else { return }
        await edit({ dashboard, page in Self.movePage(at: page, to: to, in: &dashboard.pages) },
                   then: { selectedPage = to })
    }

    /// Deletes the current page; the only page is replaced by an empty one.
    public func deletePage() async {
        await edit({ dashboard, page in Self.deletePage(at: page, in: &dashboard.pages) },
                   then: { selectedPage = max(0, selectedPage - 1) })
    }

    public func renameDashboard(to name: String) async {
        await edit { dashboard, _ in dashboard.name = Self.clean(name, or: dashboard.name) }
    }

    public func createDashboard(named name: String) async {
        let dashboard = Dashboard(name: Self.clean(name, or: "Dashboard"), pages: [DashboardPage(name: "Page 1")])
        if await save(dashboard) {
            selectedDashboardID = dashboard.id
            selectedPage = 0
        }
    }

    public func duplicateDashboard() async {
        guard let selected, let copy = DashboardExport.importing((try? JSONEncoder().encode(DashboardExport(dashboard: selected))) ?? Data()) else { return }
        var named = copy
        named.name = String("\(selected.name) copy".prefix(Dashboard.maxNameLength))
        if await save(named) { selectedDashboardID = named.id }
    }

    /// Deletes the selected dashboard. It leaves the screen at once and comes
    /// back if the Mac refuses. Whether it was the only one is decided before
    /// the request: the Mac's new list can arrive before its answer, and
    /// counting afterwards made deleting one of two start an extra dashboard.
    public func deleteDashboard() async {
        guard let selected else { return }
        guard let session else {
            Log.dashboards.info("Delete of dashboard \(selected.id, privacy: .public) skipped: not connected")
            notice = Self.connectNotice
            return
        }
        let before = dashboards
        let wasOnly = before.count <= 1
        dashboards.removeAll { $0.id == selected.id }
        selectedDashboardID = dashboards.first?.id
        selectedPage = 0
        editing = false
        do throws(CompanionSession.RequestError) {
            _ = try await session.request(.dashboardsDelete, DashboardDelete(id: selected.id, revision: selected.revision), as: Empty.self)
            Log.dashboards.info("Dashboard \(selected.id, privacy: .public) deleted (\(before.count - 1, privacy: .public) left)")
            let remaining = dashboards
            if let agentID { cache.update(agentID) { $0.dashboards = remaining } }
            // The only dashboard: MacBridge starts a new, empty one (design S08Dashboards).
            if wasOnly { await createDashboard(named: "My Dashboard") }
        } catch {
            Log.dashboards.error("Delete of dashboard \(selected.id, privacy: .public) refused; showing it again")
            if !dashboards.contains(where: { $0.id == selected.id }) {
                dashboards = before
                selectedDashboardID = selected.id
            }
            show(error)
        }
    }

    /// The selected dashboard as a file to share (no keys or addresses).
    public func exportSelected() -> Data? {
        guard let selected else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(DashboardExport(dashboard: selected))
        } catch {
            Log.dashboards.error("Export failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    @discardableResult
    public func importDashboard(_ data: Data) async -> Bool {
        guard let dashboard = DashboardExport.importing(data) else {
            Log.dashboards.error("Import rejected: not a MacBridge dashboard (\(data.count, privacy: .public) bytes)")
            notice = String(localized: "That file isn’t a MacBridge dashboard.", bundle: .module)
            return false
        }
        let ok = await save(dashboard)
        if ok { selectedDashboardID = dashboard.id }
        return ok
    }

    // MARK: - Saving

    /// Changes the selected dashboard on its current page, shows the change
    /// at once, runs `then` (still before any wait), and saves it with its
    /// revision. Nothing is sent when the change changed nothing.
    private func edit(_ change: (inout Dashboard, Int) -> Void, then: () -> Void = {}) async {
        guard let original = selected, !original.pages.isEmpty else { return }
        var dashboard = original
        let page = min(selectedPage, dashboard.pages.count - 1)
        change(&dashboard, page)
        guard dashboard != original else { return }
        // Show the change at once; the Mac's answer (or the stream) confirms it.
        if let index = dashboards.firstIndex(where: { $0.id == dashboard.id }) { dashboards[index] = dashboard }
        then()
        _ = await save(dashboard)
    }

    // MARK: - Edits as pure functions (tested)

    /// Changes (or removes) the placed widget `id`, on whichever page it is.
    static func updateWidget(_ id: UUID, in dashboard: inout Dashboard,
                             _ change: (inout DashboardWidget) -> Void, remove: Bool = false) {
        for page in dashboard.pages.indices {
            guard let index = dashboard.pages[page].widgets.firstIndex(where: { $0.id == id }) else { continue }
            if remove {
                dashboard.pages[page].widgets.remove(at: index)
            } else {
                change(&dashboard.pages[page].widgets[index])
            }
            return
        }
    }

    /// Moves widget `id` so it ends up at `index` (clamped to the page).
    static func move(_ id: UUID, to index: Int, in widgets: inout [DashboardWidget]) {
        guard let from = widgets.firstIndex(where: { $0.id == id }) else { return }
        let widget = widgets.remove(at: from)
        widgets.insert(widget, at: min(max(index, 0), widgets.count))
    }

    /// Moves widget `id` in front of `target`, or to the end when `target` is nil or gone.
    static func move(_ id: UUID, before target: UUID?, in widgets: inout [DashboardWidget]) {
        guard id != target, let from = widgets.firstIndex(where: { $0.id == id }) else { return }
        let widget = widgets.remove(at: from)
        let to = target.flatMap { target in widgets.firstIndex { $0.id == target } } ?? widgets.count
        widgets.insert(widget, at: to)
    }

    static func movePage(at from: Int, to: Int, in pages: inout [DashboardPage]) {
        guard pages.indices.contains(from), pages.indices.contains(to), from != to else { return }
        pages.insert(pages.remove(at: from), at: to)
    }

    /// Deletes page `index`; the only page becomes an empty "Page 1".
    static func deletePage(at index: Int, in pages: inout [DashboardPage]) {
        guard pages.indices.contains(index) else { return }
        if pages.count > 1 {
            pages.remove(at: index)
        } else {
            pages[index] = DashboardPage(name: "Page 1")
        }
    }

    @discardableResult
    private func save(_ dashboard: Dashboard) async -> Bool {
        guard let session else {
            Log.dashboards.info("Save of dashboard \(dashboard.id, privacy: .public) skipped: not connected")
            notice = Self.connectNotice
            return false
        }
        do throws(CompanionSession.RequestError) {
            let saved = try await session.request(.dashboardsSave, dashboard, as: DashboardSaved.self)
            Log.dashboards.info("Dashboard \(dashboard.id, privacy: .public) saved (revision \(saved.revision, privacy: .public))")
            if let index = dashboards.firstIndex(where: { $0.id == dashboard.id }) {
                dashboards[index].revision = saved.revision
            } else {
                var stored = dashboard
                stored.revision = saved.revision
                dashboards.append(stored)
            }
            return true
        } catch {
            show(error)
            return false
        }
    }

    private func show(_ error: CompanionSession.RequestError) {
        Log.dashboards.error("Dashboard change failed: \(String(describing: error), privacy: .public)")
        switch error {
        case let .refused(wire):
            notice = wire.message
            if wire.code == .storeConflict, let session { Task { await self.reload(session) } }
        case .notConnected: notice = Self.connectNotice
        case .timedOut: notice = String(localized: "The Mac didn’t answer.", bundle: .module)
        case .unexpectedResponse: notice = String(localized: "The Mac answered something unexpected.", bundle: .module)
        }
    }

    private func reload(_ session: CompanionSession) async {
        do throws(CompanionSession.RequestError) {
            let list = try await session.request(.dashboardsList, Empty(), as: DashboardList.self)
            received(list.dashboards)
        } catch {
            Log.dashboards.error("Reload after a conflict failed: \(String(describing: error), privacy: .public)")
        }
    }

    static func clean(_ name: String, or fallback: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(Dashboard.maxNameLength))
    }
}

extension DashboardsModel {
    /// Screenshots and UI tests: a dashboard of the demo catalog.
    public func loadDemo() {
        dashboards = [Dashboard(name: "Studio Mac", pages: [
            DashboardPage(name: "Activity", widgets: [
                DashboardWidget(kind: "cpu.overview", size: .medium),
                DashboardWidget(kind: "memory.overview", size: .medium),
            ]),
            DashboardPage(name: "Controls"),
        ])]
        loaded = true
    }
}
