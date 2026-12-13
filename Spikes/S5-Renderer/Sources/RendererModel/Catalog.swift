import Foundation

public struct WidgetCatalog: Codable, Sendable, Equatable {
    public var catalogVersion: Int
    public var widgets: [WidgetDefinition]
}

public struct WidgetDefinition: Codable, Sendable, Equatable, Identifiable {
    public var id: String                  // widget kind, e.g. "cpu.gauge"
    public var minRendererLevel: Int
    public var title: String               // already localized by the agent
    public var root: UINode
    public var fallback: UINode?           // shown by renderers below minRendererLevel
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

/// Sample catalogs shipped with the spike (also used by the tests).
public enum SampleCatalogs {
    public static var v1: Data {
        get throws {
            guard let url = Bundle.module.url(forResource: "catalog-v1", withExtension: "json", subdirectory: "Samples") else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try Data(contentsOf: url)
        }
    }
}
