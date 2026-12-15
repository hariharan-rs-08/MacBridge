import Foundation

/// An append-only log of JSON lines (FR-14 audit log): rotated when the
/// current file passes `maxBytes`, entries older than `keepDays` dropped
/// when rotating. Files are 0600.
public final class JSONLinesLog<Entry: Codable & Sendable>: @unchecked Sendable {
    public let folder: URL
    public let name: String
    public let maxBytes: Int
    public let keepDays: Int
    private let lock = NSLock()
    private let dated: (Entry) -> Date

    public init(folder: URL, name: String, maxBytes: Int = 5 << 20, keepDays: Int = 30, dated: @escaping (Entry) -> Date) {
        self.folder = folder
        self.name = name
        self.maxBytes = maxBytes
        self.keepDays = keepDays
        self.dated = dated
    }

    public var current: URL { folder.appendingPathComponent("\(name).jsonl") }
    public var previous: URL { folder.appendingPathComponent("\(name).1.jsonl") }

    public func append(_ entry: Entry) {
        lock.withLock {
            do { try AtomicFile.makeFolder(folder) } catch {
                Log.store.error("Log \(self.name, privacy: .public): couldn't create its folder: \(String(describing: error), privacy: .public)")
            }
            var line: Data
            do { line = try Self.encoder.encode(entry) } catch {
                Log.store.error("Log \(self.name, privacy: .public): couldn't encode an entry: \(String(describing: error), privacy: .public)")
                return
            }
            line.append(0x0A)
            if !FileManager.default.fileExists(atPath: current.path) {
                FileManager.default.createFile(atPath: current.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            let handle: FileHandle
            do { handle = try FileHandle(forWritingTo: current) } catch {
                Log.store.error("Log \(self.name, privacy: .public): couldn't open \(self.current.path) for appending: \(String(describing: error), privacy: .public)")
                return
            }
            defer { try? handle.close() }
            do {
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } catch {
                Log.store.error("Log \(self.name, privacy: .public): append failed: \(String(describing: error), privacy: .public)")
            }
            if let size = try? handle.offset(), size > UInt64(maxBytes) { rotate() }
        }
    }

    /// Newest first, from both files, within `keepDays`.
    public func entries(limit: Int = 1000, now: Date = Date()) -> [Entry] {
        lock.withLock {
            let cutoff = now.addingTimeInterval(-Double(keepDays) * 86_400)
            var result: [Entry] = []
            var undecodable = 0
            for file in [current, previous] {
                guard let data = FileManager.default.contents(atPath: file.path) else { continue }
                for line in data.split(separator: 0x0A) {
                    guard let entry = try? Self.decoder.decode(Entry.self, from: Data(line)) else {
                        undecodable += 1
                        continue
                    }
                    if dated(entry) >= cutoff { result.append(entry) }
                }
            }
            if undecodable > 0 {
                Log.store.error("Log \(self.name, privacy: .public): skipped \(undecodable, privacy: .public) undecodable lines")
            }
            return Array(result.sorted { dated($0) > dated($1) }.prefix(limit))
        }
    }

    private func rotate() {
        if FileManager.default.fileExists(atPath: previous.path) {
            do { try FileManager.default.removeItem(at: previous) } catch {
                Log.store.error("Log \(self.name, privacy: .public): couldn't remove the previous file while rotating: \(String(describing: error), privacy: .public)")
            }
        }
        do {
            try FileManager.default.moveItem(at: current, to: previous)
            Log.store.info("Log \(self.name, privacy: .public) rotated (passed \(self.maxBytes, privacy: .public) bytes)")
        } catch {
            Log.store.error("Log \(self.name, privacy: .public): rotation failed: \(String(describing: error), privacy: .public)")
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
