import CryptoKit
import Foundation
import Testing
@testable import AgentStore

struct Item: Codable, Sendable, Equatable {
    var name: String
    var count: Int
    var at: Date
}

private func folder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("agentstore-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let key = InMemoryStoreKey(Data(repeating: 7, count: 32))
private let sample = [Item(name: "iPhone", count: 1, at: Date(timeIntervalSince1970: 1_800_000_000))]

@Suite("VersionedStore (docs 4.15)")
struct VersionedStoreTests {
    @Test func moduleIsLinked() { #expect(AgentStoreModule.name == "AgentStore") }

    @Test func missingFileLoadsAsNil() throws {
        let store = VersionedStore<[Item]>(name: "devices", folder: folder(), schemaVersion: 1, signer: key)
        #expect(try store.load() == nil)
    }

    @Test func roundTripSignedWithPermissions() throws {
        let store = VersionedStore<[Item]>(name: "devices", folder: folder(), schemaVersion: 1, signer: key)
        try store.save(sample, revision: 4)
        let loaded = try #require(try store.load())
        #expect(loaded.value == sample && loaded.revision == 4 && loaded.migratedFrom == nil)
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let text = try String(contentsOf: store.url, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2, "header line + data line")
        #expect(text.contains("\"name\":\"iPhone\""), "data stays readable")
    }

    @Test func editedDataIsRefusedAndQuarantined() throws {
        let store = VersionedStore<[Item]>(name: "devices", folder: folder(), schemaVersion: 1, signer: key)
        try store.save(sample, revision: 1)
        var text = try String(contentsOf: store.url, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"count\":1", with: "\"count\":2")
        try text.write(to: store.url, atomically: true, encoding: .utf8)
        #expect(throws: StoreLoadProblem.signatureInvalid) { try store.load() }
        #expect(!FileManager.default.fileExists(atPath: store.url.path), "moved aside, never overwritten")
        #expect(store.quarantinedFiles().count == 1)
    }

    @Test func editedHeaderRevisionIsRefused() throws {
        let store = VersionedStore<[Item]>(name: "devices", folder: folder(), schemaVersion: 1, signer: key)
        try store.save(sample, revision: 1)
        let text = try String(contentsOf: store.url, encoding: .utf8).replacingOccurrences(of: "\"revision\":1", with: "\"revision\":9")
        try text.write(to: store.url, atomically: true, encoding: .utf8)
        #expect(throws: StoreLoadProblem.signatureInvalid) { try store.load() }
    }

    @Test func anotherKeyIsRefused() throws {
        let dir = folder()
        try VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 1, signer: key).save(sample, revision: 1)
        let other = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 1, signer: InMemoryStoreKey())
        #expect(throws: StoreLoadProblem.signatureInvalid) { try other.load() }
    }

    @Test func anotherStoresFileIsRefused() throws {
        let dir = folder()
        let automations = VersionedStore<[Item]>(name: "automations", folder: dir, schemaVersion: 1, signer: key)
        try automations.save(sample, revision: 1)
        try FileManager.default.copyItem(at: automations.url, to: dir.appendingPathComponent("devices.json"))
        let devices = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 1, signer: key)
        #expect(throws: StoreLoadProblem.signatureInvalid) { try devices.load() }
    }

    @Test func unsignedFileIsRefused() throws {
        let dir = folder()
        try VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 1).save(sample, revision: 1)
        let signed = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 1, signer: key)
        #expect(throws: StoreLoadProblem.signatureInvalid) { try signed.load() }
    }

    @Test func garbageIsQuarantined() throws {
        let store = VersionedStore<[Item]>(name: "devices", folder: folder(), schemaVersion: 1, signer: key)
        try Data("hello".utf8).write(to: store.url)
        #expect(throws: StoreLoadProblem.self) { try store.load() }
        #expect(store.quarantinedFiles().count == 1)
    }

    @Test func migratesBacksUpAndRewrites() throws {
        let dir = folder()
        // Version 1 stored `n` instead of `name`.
        struct OldItem: Codable, Sendable { var n: String; var count: Int; var at: Date }
        let v1 = VersionedStore<[OldItem]>(name: "devices", folder: dir, schemaVersion: 1, signer: key)
        try v1.save([OldItem(n: "iPad", count: 3, at: Date(timeIntervalSince1970: 0))], revision: 5)

        let rename: StoreMigration = { data in
            var array = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
            for i in array.indices { array[i]["name"] = array[i].removeValue(forKey: "n") }
            return try JSONSerialization.data(withJSONObject: array)
        }
        let v2 = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 2, migrations: [1: rename], signer: key)
        let loaded = try #require(try v2.load())
        #expect(loaded.value.first?.name == "iPad" && loaded.migratedFrom == 1)
        #expect(v2.backupFiles().count == 1)
        let again = try #require(try v2.load())
        #expect(again.migratedFrom == nil, "the file was rewritten in the current schema")
        #expect(again.revision == 6)
    }

    @Test func missingMigrationFails() throws {
        let dir = folder()
        try VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 1, signer: key).save(sample, revision: 1)
        let v3 = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 3, migrations: [1: { $0 }], signer: key)
        #expect(throws: StoreLoadProblem.migrationFailed(from: 2, "no migration from version 2")) { try v3.load() }
        #expect(FileManager.default.fileExists(atPath: v3.url.path), "left in place")
    }

    @Test func newerSchemaIsLeftAlone() throws {
        let dir = folder()
        try VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 5, signer: key).save(sample, revision: 1)
        let old = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 2, signer: key)
        #expect(throws: StoreLoadProblem.newerSchema(found: 5, supported: 2)) { try old.load() }
        #expect(throws: StoreSaveError.refusedNewerSchema) { try old.save(sample, revision: 2) }
        #expect(FileManager.default.fileExists(atPath: old.url.path))
    }

    @Test func keepsOnlyThreeBackups() throws {
        let dir = folder()
        var version = 1
        try VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 1, signer: key).save(sample, revision: 1)
        for next in 2...6 {
            let store = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: next,
                                               migrations: Dictionary(uniqueKeysWithValues: (1..<next).map { ($0, { (d: Data) in d } as StoreMigration) }),
                                               signer: key)
            _ = try store.load()
            version = next
        }
        let store = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: version, signer: key)
        #expect(store.backupFiles().count == 3)
    }

    @Test func atomicWriteLeavesNoTemporaryFiles() throws {
        let dir = folder()
        let store = VersionedStore<[Item]>(name: "devices", folder: dir, schemaVersion: 1, signer: key)
        for revision in 1...20 { try store.save(sample, revision: revision) }
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(names == ["devices.json"])
    }
}

/// Real Keychain: local runs only (CI keychains can be locked).
@Suite("KeychainStoreKey", .enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_KEYCHAIN_TESTS"] == "1"))
struct KeychainStoreKeyTests {
    @Test func createsOnceThenReadsBack() throws {
        let provider = KeychainStoreKey(service: "com.macbridge.test.\(UUID().uuidString)", dataProtection: false)
        defer { provider.delete() }
        let first = try provider.key()
        let second = try provider.key()
        #expect(first.withUnsafeBytes { Data($0) } == second.withUnsafeBytes { Data($0) })
    }
}

struct LogLine: Codable, Sendable, Equatable {
    var at: Date
    var text: String
}

@Suite("JSONLinesLog (FR-14)")
struct JSONLinesLogTests {
    @Test func appendsReadsNewestFirstAndRotates() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString)")
        let log = JSONLinesLog<LogLine>(folder: dir, name: "audit", maxBytes: 400) { $0.at }
        for index in 0..<20 { log.append(LogLine(at: Date(timeIntervalSince1970: 1_800_000_000 + Double(index)), text: "entry \(index)")) }
        let entries = log.entries(now: Date(timeIntervalSince1970: 1_800_000_100))
        #expect(entries.first?.text == "entry 19")
        #expect(FileManager.default.fileExists(atPath: log.previous.path), "rotated")
        #expect(entries.count < 20, "the oldest rotated away")
        let mode = try FileManager.default.attributesOfItem(atPath: log.current.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func oldEntriesAreNotShown() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID().uuidString)")
        let log = JSONLinesLog<LogLine>(folder: dir, name: "audit") { $0.at }
        log.append(LogLine(at: Date(timeIntervalSince1970: 0), text: "ancient"))
        log.append(LogLine(at: Date(), text: "today"))
        #expect(log.entries().map(\.text) == ["today"])
    }
}
