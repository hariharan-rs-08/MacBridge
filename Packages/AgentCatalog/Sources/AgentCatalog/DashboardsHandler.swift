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
        let loaded: VersionedStore<[Dashboard]>.Loaded?
        do {
            loaded = try store.load()
        } catch {
            Log.catalog.error("Couldn't load dashboards; starting from the defaults: \(String(describing: error), privacy: .public)")
            loaded = nil
        }
        if let loaded {
            dashboards = loaded.value
            revision = loaded.revision
            Log.catalog.info("Loaded \(loaded.value.count, privacy: .public) dashboards (revision \(loaded.revision, privacy: .public))")
        } else {
            dashboards = defaults()
            Log.catalog.notice("Created \(self.dashboards?.count ?? 0, privacy: .public) default dashboards")
            persist()
        }
        return dashboards ?? []
    }

    public func subscribe(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> OperationStream {
        let id = UUID()
        let (events, continuation) = AsyncStream.makeStream(of: (any BridgeBody).self, bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        Log.catalog.info("Dashboards subscriber \(id.uuidString, privacy: .public) added (\(self.subscribers.count, privacy: .public) total)")
        continuation.onTermination = { _ in Task { await self.remove(id) } }
        return OperationStream(first: DashboardList(dashboards: all()), events: events)
    }

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        var list = all()
        switch request.header.op {
        case .dashboardsList?:
            return DashboardList(dashboards: list)
        case .dashboardsSave?:
            guard var dashboard = request.body(as: Dashboard.self) else {
                Log.catalog.notice("dashboards.save rejected: body isn't a dashboard")
                throw WireError(code: .invalidInput, message: "Not a dashboard.")
            }
            if let problem = dashboard.problem {
                Log.catalog.notice("dashboards.save rejected for \(dashboard.id.uuidString, privacy: .public): \(problem, privacy: .public)")
                throw WireError(code: .invalidInput, message: problem)
            }
            if let index = list.firstIndex(where: { $0.id == dashboard.id }) {
                guard list[index].revision == dashboard.revision else {
                    Log.catalog.notice("dashboards.save conflict for \(dashboard.id.uuidString, privacy: .public): sent revision \(dashboard.revision, privacy: .public), stored \(list[index].revision, privacy: .public)")
                    throw Self.conflict(list[index])
                }
                dashboard.revision += 1
                list[index] = dashboard
                Log.catalog.info("Dashboard \(dashboard.id.uuidString, privacy: .public) edited (revision \(dashboard.revision, privacy: .public))")
            } else {
                guard list.count < Self.maxDashboards else {
                    Log.catalog.notice("dashboards.save rejected: already \(list.count, privacy: .public) dashboards")
                    throw WireError(code: .invalidInput, message: "At most 20 dashboards.")
                }
                dashboard.revision = 1
                list.append(dashboard)
                Log.catalog.info("Dashboard \(dashboard.id.uuidString, privacy: .public) added (\(list.count, privacy: .public) total)")
            }
            dashboards = list
            persist()
            broadcast()
            return DashboardSaved(revision: dashboard.revision)
        case .dashboardsDelete?:
            guard let body = request.body(as: DashboardDelete.self), let index = list.firstIndex(where: { $0.id == body.id }) else {
                Log.catalog.notice("dashboards.delete rejected: no such dashboard")
                throw WireError(code: .invalidInput, message: "That dashboard doesn't exist.")
            }
            guard list[index].revision == body.revision else {
                Log.catalog.notice("dashboards.delete conflict for \(body.id.uuidString, privacy: .public): sent revision \(body.revision, privacy: .public), stored \(list[index].revision, privacy: .public)")
                throw Self.conflict(list[index])
            }
            list.remove(at: index)
            Log.catalog.info("Dashboard \(body.id.uuidString, privacy: .public) removed (\(list.count, privacy: .public) left)")
            dashboards = list
            persist()
            broadcast()
            return Empty()
        default:
            Log.catalog.error("DashboardsHandler got an operation it doesn't handle: \(request.header.op?.rawValue ?? "none", privacy: .public)")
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
        do {
            try store.save(dashboards ?? [], revision: revision)
        } catch {
            Log.catalog.error("Couldn't save dashboards (revision \(self.revision, privacy: .public)): \(String(describing: error), privacy: .public)")
        }
    }

    private func broadcast() {
        let list = DashboardList(dashboards: dashboards ?? [])
        for continuation in subscribers.values { continuation.yield(list) }
    }

    private func remove(_ id: UUID) {
        subscribers[id] = nil
        Log.catalog.info("Dashboards subscriber \(id.uuidString, privacy: .public) removed (\(self.subscribers.count, privacy: .public) left)")
    }
}

extension WidgetCatalog {
    /// A first dashboard with every widget of the catalog on pages by area,
    /// each at its size in the design's first pages (CPU medium beside
    /// small Memory, Battery, Network and Disk; Now Playing and Sound
    /// Output medium, Music Apps and Shortcuts small).
    public static func firstDashboard(monitoring: [WidgetDefinition], controls: [WidgetDefinition]) -> Dashboard {
        var pages = [DashboardPage(name: "Activity", widgets: monitoring.map { DashboardWidget(kind: $0.id, size: firstSize(of: $0)) })]
        if !controls.isEmpty {
            pages.append(DashboardPage(name: "Controls", widgets: controls.map { DashboardWidget(kind: $0.id, size: firstSize(of: $0)) }))
        }
        return Dashboard(name: "My Mac", pages: pages)
    }

    static let firstSizes: [String: WidgetSize] = [
        "cpu.overview": .medium, "memory.overview": .medium, "power.overview": .small, "network.overview": .small,
        "disk.overview": .small, "media.controls": .medium, "audio.output": .medium, "media.apps": .small,
        "shortcuts.list": .small, "apps.launcher": .medium,
    ]

    /// The design's size for a widget, else medium, fitted to the sizes it offers.
    static func firstSize(of widget: WidgetDefinition) -> WidgetSize {
        widget.fitting(firstSizes[widget.id] ?? .medium)
    }
}
