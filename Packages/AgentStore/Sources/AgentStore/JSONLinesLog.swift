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
            try? AtomicFile.makeFolder(folder)
            guard var line = try? Self.encoder.encode(entry) else { return }
            line.append(0x0A)
            if !FileManager.default.fileExists(atPath: current.path) {
                FileManager.default.createFile(atPath: current.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: current) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
            if let size = try? handle.offset(), size > UInt64(maxBytes) { rotate() }
        }
    }

    /// Newest first, from both files, within `keepDays`.
    public func entries(limit: Int = 1000, now: Date = Date()) -> [Entry] {
        lock.withLock {
            let cutoff = now.addingTimeInterval(-Double(keepDays) * 86_400)
            var result: [Entry] = []
            for file in [current, previous] {
                guard let data = FileManager.default.contents(atPath: file.path) else { continue }
                for line in data.split(separator: 0x0A) {
                    if let entry = try? Self.decoder.decode(Entry.self, from: Data(line)), dated(entry) >= cutoff { result.append(entry) }
                }
            }
            return Array(result.sorted { dated($0) > dated($1) }.prefix(limit))
        }
    }

    private func rotate() {
        try? FileManager.default.removeItem(at: previous)
        try? FileManager.default.moveItem(at: current, to: previous)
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
