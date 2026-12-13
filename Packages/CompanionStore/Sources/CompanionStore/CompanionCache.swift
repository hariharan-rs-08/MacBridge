import BridgeProtocol
import Foundation

/// What a companion keeps per Mac so the dashboard shows at once, even
/// before (or without) a connection (docs 4.10 read cache, 4.14 catalog
/// cache). Nothing secret: credentials live in the Keychain.
public struct CompanionCache: Sendable {
    public let folder: URL

    public init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MacBridgeCache", isDirectory: true)) {
        self.folder = folder
    }

    public struct Entry: Codable, Sendable, Equatable {
        public var dashboards: [Dashboard]
        public var catalogVersion: Int?
        public var catalogDefinition: String?
        public var savedAt: Date

        public init(dashboards: [Dashboard] = [], catalogVersion: Int? = nil, catalogDefinition: String? = nil, savedAt: Date = Date()) {
            self.dashboards = dashboards
            self.catalogVersion = catalogVersion
            self.catalogDefinition = catalogDefinition
            self.savedAt = savedAt
        }
    }

    private func file(_ agentID: UUID) -> URL { folder.appendingPathComponent("\(agentID.uuidString).json") }

    public func load(_ agentID: UUID) -> Entry? {
        guard let data = FileManager.default.contents(atPath: file(agentID).path), data.count <= 4 << 20 else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Entry.self, from: data)
    }

    public func update(_ agentID: UUID, _ change: (inout Entry) -> Void) {
        var entry = load(agentID) ?? Entry()
        change(&entry)
        entry.savedAt = Date()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entry) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(agentID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func remove(_ agentID: UUID) {
        try? FileManager.default.removeItem(at: file(agentID))
    }
}
