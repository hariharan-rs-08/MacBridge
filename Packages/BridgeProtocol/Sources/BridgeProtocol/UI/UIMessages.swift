import Foundation

extension OperationID {
    /// The agent's widget catalog (docs 4.14).
    public static let uiCatalog: OperationID = "ui.catalog"
}

public struct UICatalogRequest: BridgeBody {
    /// The highest renderer level this companion draws.
    public var rendererLevel: Int
    /// The catalog version the companion has cached, if any.
    public var cachedVersion: Int?

    public init(rendererLevel: Int, cachedVersion: Int? = nil) {
        self.rendererLevel = rendererLevel
        self.cachedVersion = cachedVersion
    }
}

/// The catalog as JSON text, not as nested JSON: the companion checks the
/// raw nesting and size before decoding, and decodes widgets one at a time,
/// so a malformed widget can't fail the whole message (S5 findings 1 and 2).
public struct UICatalog: BridgeBody {
    public var catalogVersion: Int
    /// nil when `cachedVersion` is current.
    public var definition: String?

    public init(catalogVersion: Int, definition: String?) {
        self.catalogVersion = catalogVersion
        self.definition = definition
    }

    /// Encodes a catalog the way agents send it.
    public static func encoding(_ catalog: WidgetCatalog) throws -> UICatalog {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return UICatalog(catalogVersion: catalog.catalogVersion,
                         definition: String(decoding: try encoder.encode(catalog), as: UTF8.self))
    }
}
