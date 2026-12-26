import Foundation

/// The agent's widgets (docs 4.14, ADR-020).
public struct WidgetCatalog: Codable, Sendable, Equatable {
    public var catalogVersion: Int
    public var widgets: [WidgetDefinition]

    public init(catalogVersion: Int, widgets: [WidgetDefinition]) {
        self.catalogVersion = catalogVersion
        self.widgets = widgets
    }
}

public struct WidgetDefinition: Codable, Sendable, Equatable, Identifiable {
    public var id: String                  // widget kind, e.g. "cpu.gauge"
    public var minRendererLevel: Int
    public var title: String               // already localized by the agent
    public var root: UINode
    public var fallback: UINode?           // shown by renderers below minRendererLevel
    /// One line for Add Widget ("Load now and over the last minutes"). Level 2.
    public var summary: String?
    /// SF Symbol shown beside the title. Level 2.
    public var symbol: String?
    /// Level 6: an icon built into the companion (`BundledIcon`, a logo)
    /// shown in Add Widget instead of `symbol` when the companion has it.
    public var image: String?
    /// Sizes the widget comes in; nil means every size. Level 2.
    public var sizes: [WidgetSize]?
    /// A layout per size (keyed by `WidgetSize` raw value); `root` is used
    /// for sizes without one. Level 2.
    public var layouts: [String: UINode]?
    /// Settings people can change for one placed widget; values are stored in
    /// `DashboardWidget.configuration` and read through `$config.<key>`. Level 2.
    public var options: [WidgetOption]?

    public init(id: String, minRendererLevel: Int = 1, title: String, root: UINode, fallback: UINode? = nil,
                summary: String? = nil, symbol: String? = nil, sizes: [WidgetSize]? = nil,
                layouts: [WidgetSize: UINode]? = nil, options: [WidgetOption]? = nil, image: String? = nil) {
        self.image = image
        self.id = id
        self.minRendererLevel = minRendererLevel
        self.title = title
        self.root = root
        self.fallback = fallback
        self.summary = summary
        self.symbol = symbol
        self.sizes = sizes
        self.layouts = layouts.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) }
        self.options = options
    }

    /// Sizes offered, in order small, medium, large.
    public var offeredSizes: [WidgetSize] {
        guard let sizes, !sizes.isEmpty else { return WidgetSize.allCases }
        return WidgetSize.allCases.filter(sizes.contains)
    }

    /// The nearest offered size to `size` (a dashboard may hold a size the widget no longer offers).
    public func fitting(_ size: WidgetSize) -> WidgetSize {
        let offered = offeredSizes
        if offered.contains(size) { return size }
        let order = WidgetSize.allCases
        let index = order.firstIndex(of: size) ?? 1
        return offered.min { abs(order.firstIndex(of: $0)! - index) < abs(order.firstIndex(of: $1)! - index) } ?? size
    }

    /// The layout to draw at `size`.
    public func layout(for size: WidgetSize) -> UINode {
        layouts?[fitting(size).rawValue] ?? root
    }
}

/// A catalog as received: widgets that failed to decode are kept as errors,
/// so one bad widget doesn't take the whole catalog down.
struct ReceivedCatalog: Decodable {
    let catalogVersion: Int
    let widgets: [Lossy]

    struct Lossy: Decodable {
        let result: Result<WidgetDefinition, DecodeFailure>

        init(from decoder: Decoder) throws {
            do {
                result = .success(try WidgetDefinition(from: decoder))
            } catch {
                struct IDOnly: Decodable { let id: String? }
                let id = (try? IDOnly(from: decoder))?.id
                result = .failure(DecodeFailure(id: id, message: Self.describe(error)))
            }
        }

        private static func describe(_ error: Error) -> String {
            guard let error = error as? DecodingError else { return String(describing: error) }
            func path(_ context: DecodingError.Context) -> String {
                context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            }
            switch error {
            case let .keyNotFound(key, context): return "missing \"\(key.stringValue)\" at \(path(context).isEmpty ? "widget" : path(context))"
            case let .typeMismatch(_, context), let .valueNotFound(_, context), let .dataCorrupted(context):
                return "\(context.debugDescription) at \(path(context))"
            @unknown default: return String(describing: error)
            }
        }
    }

    struct DecodeFailure: Error {
        let id: String?
        let message: String
    }
}
