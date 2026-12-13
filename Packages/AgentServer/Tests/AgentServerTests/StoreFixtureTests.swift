import AgentStore
import Foundation
import Testing
@testable import AgentServer

/// Every released `devices.json` schema stays loadable (docs 4.15). The
/// fixture is signed with a fixed test key; set MACBRIDGE_WRITE_FIXTURES=1 to
/// regenerate it when a new schema version is released (add, never replace).
@Suite("Stored schema fixtures")
struct StoreFixtureTests {
    static let key = InMemoryStoreKey(Data(repeating: 0x42, count: 32))
    static let expected = DeviceRecord(
        id: UUID(uuidString: "8C1D3A2E-5B6F-4A7C-9D8E-1F2A3B4C5D6E")!,
        pin: SPKIPinFixture.pin, name: "Fixture iPhone", platform: "iOS", model: "iPhone18,2",
        pairedAt: Date(timeIntervalSince1970: 1_800_000_000), grants: ["system.metrics.read"],
        usbLinkKey: Data(repeating: 9, count: 32), revoked: false)

    @Test func schema1Loads() async throws {
        let source = try #require(Bundle.module.url(forResource: "devices.v1", withExtension: "json", subdirectory: "Fixtures"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fixture-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: dir.appendingPathComponent("devices.json"))
        let registry = PersistentDeviceRegistry(folder: dir, key: Self.key)
        #expect(await registry.loadProblem == nil)
        #expect(await registry.all() == [Self.expected])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_WRITE_FIXTURES"] == "1"))
    func writeSchema1() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        let store = VersionedStore<[DeviceRecord]>(name: "devices", folder: dir, schemaVersion: 1, signer: Self.key)
        try store.save([Self.expected], revision: 1)
        try FileManager.default.moveItem(at: store.url, to: dir.appendingPathComponent("devices.v1.json"))
    }
}

import BridgeSecurity
import BridgeTestSupport
enum SPKIPinFixture {
    static let pin = TestIdentities.load(.device).pin
}
