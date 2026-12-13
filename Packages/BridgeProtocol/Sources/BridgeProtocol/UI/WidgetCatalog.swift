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

    public init(id: String, minRendererLevel: Int = 1, title: String, root: UINode, fallback: UINode? = nil) {
        self.id = id
        self.minRendererLevel = minRendererLevel
        self.title = title
        self.root = root
        self.fallback = fallback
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
