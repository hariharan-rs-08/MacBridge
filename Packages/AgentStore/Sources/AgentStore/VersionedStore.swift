import CryptoKit
import Foundation

/// Why a stored file couldn't be used. The file is never overwritten in
/// these cases: corrupt and unsigned files are moved to `Quarantine/` and the
/// app shows what is affected (docs 4.15).
public enum StoreLoadProblem: Error, Sendable, Equatable {
    case unreadable(String)              // not our format, or the data doesn't decode
    case signatureInvalid                // edited, or signed with another key
    case newerSchema(found: Int, supported: Int)   // written by a newer app; left untouched
    case migrationFailed(from: Int, String)
    case key(StoreKeyError)
}

public enum StoreSaveError: Error, Sendable, Equatable {
    case io(StoreIOError)
    case key(StoreKeyError)
    case encoding(String)
    /// The file on disk is newer than this app understands; saving would destroy it.
    case refusedNewerSchema
}

/// One migration step: the raw `data` JSON of version n -> version n + 1.
public typealias StoreMigration = @Sendable (Data) throws -> Data

/// A file of the form (docs 4.15):
///
///     {"schemaVersion":2,"revision":17,"signature":"<base64url HMAC>"}
///     {...data as compact JSON...}
///
/// The header and the data are separate lines so the signature covers the
/// exact bytes of the data (no re-encoding), while the file stays readable.
/// The HMAC covers `"<name>|<schemaVersion>|<revision>|" + data`, so a file
/// can't be swapped for another store's file or an older revision's header.
public struct VersionedStore<Value: Codable & Sendable>: Sendable {
    public let name: String
    public let folder: URL
    public let schemaVersion: Int
    public let migrations: [Int: StoreMigration]   // key: the version a step starts from
    public let signer: (any StoreKeyProvider)?
    public let keepBackups = 3

    public init(name: String, folder: URL, schemaVersion: Int, migrations: [Int: StoreMigration] = [:],
                signer: (any StoreKeyProvider)? = nil) {
        self.name = name
        self.folder = folder
        self.schemaVersion = schemaVersion
        self.migrations = migrations
        self.signer = signer
    }

    public var url: URL { folder.appendingPathComponent("\(name).json") }
    public var backups: URL { folder.appendingPathComponent("Backups") }
    public var quarantine: URL { folder.appendingPathComponent("Quarantine") }

    public struct Loaded: Sendable {
        public var value: Value
        public var revision: Int
        public var migratedFrom: Int?
    }

    struct Header: Codable {
        var schemaVersion: Int
        var revision: Int
        var signature: String?
    }

    /// `nil` when there is no file yet.
    public func load() throws(StoreLoadProblem) -> Loaded? {
        guard let bytes = FileManager.default.contents(atPath: url.path) else { return nil }
        guard let newline = bytes.firstIndex(of: 0x0A),
              let header = try? JSONDecoder().decode(Header.self, from: bytes[..<newline]) else {
            moveToQuarantine()
            throw .unreadable("not a MacBridge store file")
        }
        var data = Data(bytes[bytes.index(after: newline)...])
        if data.last == 0x0A { data.removeLast() }

        if header.schemaVersion > schemaVersion {
            throw .newerSchema(found: header.schemaVersion, supported: schemaVersion)
        }
        if let signer {
            let key: SymmetricKey
            do { key = try signer.key() } catch { throw .key(error) }
            guard let signature = header.signature.flatMap(Self.base64URLDecode),
                  HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: signed(header.schemaVersion, header.revision, data), using: key)
            else {
                moveToQuarantine()
                throw .signatureInvalid
            }
        }
        var migratedFrom: Int?
        if header.schemaVersion < schemaVersion {
            migratedFrom = header.schemaVersion
            backUp(bytes, version: header.schemaVersion)
            for version in header.schemaVersion..<schemaVersion {
                guard let step = migrations[version] else {
                    throw .migrationFailed(from: version, "no migration from version \(version)")
                }
                do { data = try step(data) } catch { throw .migrationFailed(from: version, "\(error)") }
            }
        }
        let value: Value
        do {
            value = try Self.decoder.decode(Value.self, from: data)
        } catch {
            if migratedFrom == nil { moveToQuarantine() }
            throw .unreadable("\(error)")
        }
        if migratedFrom != nil {
            // Rewrite in the current schema so the migration runs once.
            try? write(value, revision: header.revision + 1)
        }
        return Loaded(value: value, revision: header.revision, migratedFrom: migratedFrom)
    }

    /// Writes `value` as `revision`. Refuses to overwrite a file from a newer app.
    public func save(_ value: Value, revision: Int) throws(StoreSaveError) {
        if let bytes = FileManager.default.contents(atPath: url.path),
           let newline = bytes.firstIndex(of: 0x0A),
           let header = try? JSONDecoder().decode(Header.self, from: bytes[..<newline]),
           header.schemaVersion > schemaVersion {
            throw .refusedNewerSchema
        }
        try write(value, revision: revision)
    }

    private func write(_ value: Value, revision: Int) throws(StoreSaveError) {
        let data: Data
        do { data = try Self.encoder.encode(value) } catch { throw .encoding("\(error)") }
        var header = Header(schemaVersion: schemaVersion, revision: revision, signature: nil)
        if let signer {
            let key: SymmetricKey
            do { key = try signer.key() } catch { throw .key(error) }
            let mac = HMAC<SHA256>.authenticationCode(for: signed(schemaVersion, revision, data), using: key)
            header.signature = Self.base64URLEncode(Data(mac))
        }
        let headerBytes: Data
        do { headerBytes = try Self.encoder.encode(header) } catch { throw .encoding("\(error)") }
        do {
            try AtomicFile.write(headerBytes + Data([0x0A]) + data + Data([0x0A]), to: url)
        } catch {
            throw .io(error)
        }
    }

    /// Restores the newest backup (the Mac app's "Restore backup" action).
    public func backupFiles() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: backups.path)) ?? []
        return names.filter { $0.hasPrefix("\(name).") }.sorted().map { backups.appendingPathComponent($0) }
    }

    public func quarantinedFiles() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: quarantine.path)) ?? []
        return names.filter { $0.hasPrefix("\(name).") }.sorted().map { quarantine.appendingPathComponent($0) }
    }

    // MARK: - Helpers

    private func signed(_ version: Int, _ revision: Int, _ data: Data) -> Data {
        Data("\(name)|\(version)|\(revision)|".utf8) + data
    }

    private func backUp(_ bytes: Data, version: Int) {
        let stamp = Self.stamp()
        try? AtomicFile.write(bytes, to: backups.appendingPathComponent("\(name).v\(version).\(stamp).json"))
        let old = backupFiles()
        for file in old.dropLast(keepBackups) { try? FileManager.default.removeItem(at: file) }
    }

    private func moveToQuarantine() {
        try? AtomicFile.makeFolder(quarantine)
        let target = quarantine.appendingPathComponent("\(name).\(Self.stamp()).json")
        try? FileManager.default.moveItem(at: url, to: target)
    }

    private static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss.SSS"
        return formatter.string(from: Date()) + "-" + UUID().uuidString.prefix(4)
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        encoder.dataEncodingStrategy = .base64
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        decoder.dataDecodingStrategy = .base64
        return decoder
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        return Data(base64Encoded: base64)
    }
}
