import BridgeProtocol
import Foundation

/// What a companion keeps per Mac so the dashboard shows at once, even
/// before (or without) a connection (docs 4.10 read cache, 4.14 catalog
/// cache). Nothing secret: credentials live in the Keychain.
///
/// Files are read and written on its own queue, never on the main thread.
/// Changes run in the order they were asked for, and `load` sees them.
public actor CompanionCache {
    public nonisolated let folder: URL
    private let queue = DispatchSerialQueue(label: "macbridge.companion-cache", qos: .utility)
    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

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
        guard let data = FileManager.default.contents(atPath: file(agentID).path) else {
            Log.cache.debug("No cache for agent \(agentID, privacy: .public)")
            return nil
        }
        guard data.count <= 4 << 20 else {
            Log.cache.error("Cache for agent \(agentID, privacy: .public) ignored: \(data.count, privacy: .public) bytes is too large")
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(Entry.self, from: data)
        } catch {
            Log.cache.error("Cache for agent \(agentID, privacy: .public) unreadable: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Changes the Mac's entry, soon; the caller doesn't wait.
    public nonisolated func update(_ agentID: UUID, _ change: @escaping @Sendable (inout Entry) -> Void) {
        queue.async { self.assumeIsolated { $0.write(agentID, change) } }
    }

    /// Forgets the Mac's entry, soon.
    public nonisolated func remove(_ agentID: UUID) {
        queue.async { self.assumeIsolated { $0.delete(agentID) } }
    }

    private func write(_ agentID: UUID, _ change: (inout Entry) -> Void) {
        var entry = load(agentID) ?? Entry()
        change(&entry)
        entry.savedAt = Date()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data: Data
        do {
            data = try encoder.encode(entry)
        } catch {
            Log.cache.error("Cache for agent \(agentID, privacy: .public) not saved: encoding failed: \(String(describing: error), privacy: .public)")
            return
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            Log.cache.error("Cache folder couldn't be created: \(String(describing: error), privacy: .public)")
        }
        do {
            try data.write(to: file(agentID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Log.cache.debug("Cache for agent \(agentID, privacy: .public) saved (\(data.count, privacy: .public) bytes)")
        } catch {
            Log.cache.error("Cache for agent \(agentID, privacy: .public) not saved: \(String(describing: error), privacy: .public)")
        }
    }

    private func delete(_ agentID: UUID) {
        do {
            try FileManager.default.removeItem(at: file(agentID))
            Log.cache.info("Cache for agent \(agentID, privacy: .public) removed")
        } catch CocoaError.fileNoSuchFile {
            // Nothing cached: nothing to remove.
        } catch {
            Log.cache.error("Cache for agent \(agentID, privacy: .public) not removed: \(String(describing: error), privacy: .public)")
        }
    }
}
