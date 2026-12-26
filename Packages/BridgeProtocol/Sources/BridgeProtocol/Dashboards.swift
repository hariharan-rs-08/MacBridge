import Foundation

// Phase 4: dashboards (docs 4.10, FR-09). Stored by the agent; every
// paired device sees the same ones.

extension OperationID {
    /// Streams the dashboards: the list now, then again after every change.
    public static let dashboardsList: OperationID = "dashboards.list"
    public static let dashboardsSave: OperationID = "dashboards.save"
    public static let dashboardsDelete: OperationID = "dashboards.delete"
}

/// How much room a widget takes: small = 1 column, medium = 2, large = the
/// whole row. Unknown values from a newer companion fall back to medium.
public enum WidgetSize: String, Codable, Sendable, CaseIterable {
    case small, medium, large

    public init(from decoder: Decoder) throws {
        self = WidgetSize(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .medium
    }

    public var next: WidgetSize {
        switch self {
        case .small: .medium
        case .medium: .large
        case .large: .small
        }
    }
}

public struct DashboardWidget: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// A widget ID from the agent's catalog ("cpu.overview").
    public var kind: String
    public var size: WidgetSize
    public var configVersion: Int
    /// Values for the widget's options; never code or secrets (4.10).
    public var configuration: [String: ParamValue]

    public init(id: UUID = UUID(), kind: String, size: WidgetSize = .medium, configVersion: Int = 1,
                configuration: [String: ParamValue] = [:]) {
        self.id = id
        self.kind = kind
        self.size = size
        self.configVersion = configVersion
        self.configuration = configuration
    }
}

public struct DashboardPage: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var widgets: [DashboardWidget]
    /// The page's icon: an SF Symbol name chosen on a device (design S23).
    /// Nil on older pages; devices then pick one from the name.
    public var symbol: String?

    public init(id: UUID = UUID(), name: String, widgets: [DashboardWidget] = [], symbol: String? = nil) {
        self.id = id
        self.name = name
        self.widgets = widgets
        self.symbol = symbol
    }

    /// An SF Symbol name: lowercase letters, digits and dots, up to 64.
    public static func isSymbolName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && name.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "." }
    }
}

public struct Dashboard: BridgeBody, Identifiable {
    public var id: UUID
    /// Increases on every save; a save based on an older one is refused (4.10).
    public var revision: Int
    public var name: String
    public var pages: [DashboardPage]

    public init(id: UUID = UUID(), revision: Int = 0, name: String, pages: [DashboardPage]) {
        self.id = id
        self.revision = revision
        self.name = name
        self.pages = pages
    }

    /// Limits checked by the agent on save.
    public static let maxPages = 10
    public static let maxWidgetsPerPage = 30
    public static let maxNameLength = 64

    /// Nil when the dashboard is within the limits, else why not.
    public var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty || name.count > Self.maxNameLength { return "The name must be 1–64 characters." }
        if pages.isEmpty || pages.count > Self.maxPages { return "A dashboard has 1–10 pages." }
        for page in pages {
            if page.name.isEmpty || page.name.count > Self.maxNameLength { return "Page names must be 1–64 characters." }
            if page.widgets.count > Self.maxWidgetsPerPage { return "A page holds at most 30 widgets." }
            if let symbol = page.symbol, !DashboardPage.isSymbolName(symbol) { return "A page icon is invalid." }
            for widget in page.widgets where widget.kind.isEmpty || widget.kind.count > 200 || widget.configuration.count > 20 {
                return "A widget is invalid."
            }
        }
        return nil
    }
}

public struct DashboardList: BridgeBody {
    public var dashboards: [Dashboard]
    public init(dashboards: [Dashboard]) { self.dashboards = dashboards }
}

public struct DashboardSaved: BridgeBody {
    public var revision: Int
    public init(revision: Int) { self.revision = revision }
}

public struct DashboardDelete: BridgeBody {
    public var id: UUID
    public var revision: Int
    public init(id: UUID, revision: Int) {
        self.id = id
        self.revision = revision
    }
}

/// An exported dashboard (FR-09 import/export): layout only, no keys or
/// addresses, so it can be shared and imported on another Mac.
public struct DashboardExport: Codable, Sendable, Equatable {
    public static let format = "macbridge.dashboard"
    public var format: String
    public var version: Int
    public var dashboard: Dashboard

    public init(dashboard: Dashboard) {
        format = Self.format
        version = 1
        var copy = dashboard
        copy.revision = 0
        self.dashboard = copy
    }

    /// Reads an export; the dashboard gets new IDs so it never replaces one.
    public static func importing(_ data: Data) -> Dashboard? {
        guard data.count <= 262_144, CatalogLoader.rawNesting(data) <= 16,
              let export = try? JSONDecoder().decode(DashboardExport.self, from: data),
              export.format == format, export.version == 1, export.dashboard.problem == nil else { return nil }
        var dashboard = export.dashboard
        dashboard.id = UUID()
        dashboard.revision = 0
        dashboard.pages = dashboard.pages.map { page in
            DashboardPage(name: page.name, widgets: page.widgets.map {
                DashboardWidget(kind: $0.kind, size: $0.size, configVersion: $0.configVersion, configuration: $0.configuration)
            })
        }
        return dashboard
    }
}
