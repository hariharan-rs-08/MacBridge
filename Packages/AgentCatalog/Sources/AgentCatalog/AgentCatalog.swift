import AgentRuntime
import BridgeProtocol
import Foundation

/// The agent's widget catalog (docs 4.14, ADR-020). Feature packages define
/// their widgets; the Mac app collects them here (docs 3.4).
public enum AgentCatalogModule {
    public static let name = "AgentCatalog"
}

/// Answers `ui.catalog`. The version is derived from the content, so any
/// change to a definition gives companions a new version to fetch.
public struct CatalogHandler: OperationHandler {
    public let catalog: WidgetCatalog
    private let encoded: UICatalog

    public init(widgets: [WidgetDefinition]) throws {
        let first = try UICatalog.encoding(WidgetCatalog(catalogVersion: 0, widgets: widgets))
        let version = Self.version(of: first.definition ?? "")
        catalog = WidgetCatalog(catalogVersion: version, widgets: widgets)
        encoded = try UICatalog.encoding(catalog)
        Log.catalog.info("Widget catalog built: version \(version, privacy: .public), \(widgets.count, privacy: .public) widgets")
    }

    public var policies: [OperationPolicy] {
        [OperationPolicy(.uiCatalog, kind: .read, permission: nil)]
    }

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        let body = request.body(as: UICatalogRequest.self)
        if body?.cachedVersion == catalog.catalogVersion {
            Log.catalog.debug("ui.catalog: companion's cached version \(self.catalog.catalogVersion, privacy: .public) is current")
            return UICatalog(catalogVersion: catalog.catalogVersion, definition: nil)
        }
        Log.catalog.debug("ui.catalog: sending version \(self.catalog.catalogVersion, privacy: .public)")
        return encoded
    }

    /// FNV-1a of the content, folded to a positive 31-bit number.
    static func version(of text: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return Int(hash % 0x7FFF_FFFF) + 1
    }
}
