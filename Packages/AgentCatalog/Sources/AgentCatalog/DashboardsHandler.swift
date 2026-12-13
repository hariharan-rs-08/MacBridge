import AgentRuntime
import AgentStore
import BridgeProtocol
import Foundation

/// Dashboards stored on the Mac (docs 4.10, FR-09): `dashboards.json`
/// (versioned, migrations from every released schema), edited by any
/// paired device with revision checks, streamed to every session.
public actor DashboardsHandler: StreamingOperationHandler {
    public static let schemaVersion = 1
    public static let maxDashboards = 20

    private let store: VersionedStore<[Dashboard]>
    private let defaults: @Sendable () -> [Dashboard]
    private var dashboards: [Dashboard]?
    private var revision = 0
    private var subscribers: [UUID: AsyncStream<any BridgeBody>.Continuation] = [:]

    public init(folder: URL, signer: (any StoreKeyProvider)? = nil, migrations: [Int: StoreMigration] = [:],
                defaults: @escaping @Sendable () -> [Dashboard]) {
        store = VersionedStore(name: "dashboards", folder: folder, schemaVersion: Self.schemaVersion, migrations: migrations, signer: signer)
        self.defaults = defaults
    }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.dashboardsList, kind: .read, permission: nil),
            OperationPolicy(.dashboardsSave, kind: .command, permission: nil, rateLimit: RateLimit(30, per: 60)),
            OperationPolicy(.dashboardsDelete, kind: .command, permission: nil),
        ]
    }

    /// The dashboards, loading them (or creating the first ones) on first use.
    public func all() -> [Dashboard] {
        if let dashboards { return dashboards }
        if let loaded = try? store.load() {
            dashboards = loaded.value
            revision = loaded.revision
        } else {
            dashboards = defaults()
            persist()
        }
        return dashboards ?? []
    }

    public func subscribe(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> OperationStream {
        let id = UUID()
        let (events, continuation) = AsyncStream.makeStream(of: (any BridgeBody).self, bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.onTermination = { _ in Task { await self.remove(id) } }
        return OperationStream(first: DashboardList(dashboards: all()), events: events)
    }

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        var list = all()
        switch request.header.op {
        case .dashboardsList?:
            return DashboardList(dashboards: list)
        case .dashboardsSave?:
            guard var dashboard = request.body(as: Dashboard.self) else { throw WireError(code: .invalidInput, message: "Not a dashboard.") }
            if let problem = dashboard.problem { throw WireError(code: .invalidInput, message: problem) }
            if let index = list.firstIndex(where: { $0.id == dashboard.id }) {
                guard list[index].revision == dashboard.revision else { throw Self.conflict(list[index]) }
                dashboard.revision += 1
                list[index] = dashboard
            } else {
                guard list.count < Self.maxDashboards else { throw WireError(code: .invalidInput, message: "At most 20 dashboards.") }
                dashboard.revision = 1
                list.append(dashboard)
            }
            dashboards = list
            persist()
            broadcast()
            return DashboardSaved(revision: dashboard.revision)
        case .dashboardsDelete?:
            guard let body = request.body(as: DashboardDelete.self), let index = list.firstIndex(where: { $0.id == body.id }) else {
                throw WireError(code: .invalidInput, message: "That dashboard doesn't exist.")
            }
            guard list[index].revision == body.revision else { throw Self.conflict(list[index]) }
            list.remove(at: index)
            dashboards = list
            persist()
            broadcast()
            return Empty()
        default:
            throw WireError(code: .unknownOperation, message: "Unknown operation.")
        }
    }

    /// `store.conflict`: someone saved first; the companion reloads (4.10).
    static func conflict(_ current: Dashboard) -> WireError {
        WireError(code: .storeConflict, message: "This dashboard was changed on another device. The newer version is shown.",
                  retryable: false, details: ["revision": "\(current.revision)"])
    }

    private func persist() {
        revision += 1
        try? store.save(dashboards ?? [], revision: revision)
    }

    private func broadcast() {
        let list = DashboardList(dashboards: dashboards ?? [])
        for continuation in subscribers.values { continuation.yield(list) }
    }

    private func remove(_ id: UUID) { subscribers[id] = nil }
}

extension WidgetCatalog {
    /// A first dashboard with every widget of the catalog on pages by area.
    public static func firstDashboard(monitoring: [WidgetDefinition], controls: [WidgetDefinition]) -> Dashboard {
        var pages = [DashboardPage(name: "Activity", widgets: monitoring.map { DashboardWidget(kind: $0.id, size: .medium) })]
        if !controls.isEmpty {
            pages.append(DashboardPage(name: "Controls", widgets: controls.map { DashboardWidget(kind: $0.id, size: .medium) }))
        }
        return Dashboard(name: "My Mac", pages: pages)
    }
}
