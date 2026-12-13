import AgentStore
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentServer

private func folder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("devices-\(UUID().uuidString)")
}

private let key = InMemoryStoreKey(Data(repeating: 3, count: 32))

private func record(_ name: String, pin: SPKIPin = TestIdentities.load(.device).pin) -> DeviceRecord {
    DeviceRecord(id: UUID(), pin: pin, name: name, platform: "iOS", model: "iPhone18,2",
                 pairedAt: Date(timeIntervalSince1970: 1_800_000_000), grants: ["system.metrics.read"],
                 usbLinkKey: Data(repeating: 1, count: 32))
}

@Suite("PersistentDeviceRegistry")
struct PersistentDeviceRegistryTests {
    @Test func survivesARestart() async {
        let dir = folder()
        let first = PersistentDeviceRegistry(folder: dir, key: key)
        let phone = record("iPhone")
        let pad = record("iPad", pin: TestIdentities.load(.stranger).pin)
        await first.add(phone)
        await first.add(pad)
        await first.revoke(pad.id)

        let second = PersistentDeviceRegistry(folder: dir, key: key)
        #expect(await second.loadProblem == nil)
        #expect(await second.all().count == 2)
        #expect(await second.device(withPin: phone.pin) == phone)
        #expect(await second.device(id: pad.id)?.revoked == true, "revoked stays revoked")
    }

    @Test func removeAndGrantsPersist() async {
        let dir = folder()
        let first = PersistentDeviceRegistry(folder: dir, key: key)
        let phone = record("iPhone")
        await first.add(phone)
        await first.setGrants(["system.metrics.read", "apps.launch"], for: phone.id)
        #expect(await PersistentDeviceRegistry(folder: dir, key: key).device(id: phone.id)?.grants.count == 2)
        await first.remove(phone.id)
        #expect(await PersistentDeviceRegistry(folder: dir, key: key).all().isEmpty)
    }

    @Test func tamperedFileStartsEmptyAndReports() async throws {
        let dir = folder()
        await PersistentDeviceRegistry(folder: dir, key: key).add(record("iPhone"))
        let url = dir.appendingPathComponent("devices.json")
        let edited = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\"revoked\":false", with: "\"revoked\":true")
        try edited.write(to: url, atomically: true, encoding: .utf8)

        let registry = PersistentDeviceRegistry(folder: dir, key: key)
        #expect(await registry.loadProblem == .signatureInvalid)
        #expect(await registry.all().isEmpty)
        await registry.startFresh()
        #expect(await registry.loadProblem == nil)
        await registry.add(record("iPhone again"))
        #expect(await PersistentDeviceRegistry(folder: dir, key: key).all().map(\.name) == ["iPhone again"])
    }

    @Test func aDifferentKeyMeansRePairing() async {
        let dir = folder()
        await PersistentDeviceRegistry(folder: dir, key: key).add(record("iPhone"))
        let registry = PersistentDeviceRegistry(folder: dir, key: InMemoryStoreKey())
        #expect(await registry.loadProblem == .signatureInvalid)
        #expect(await registry.all().isEmpty)
    }

    @Test func aNewerAppsFileIsNotOverwritten() async throws {
        let dir = folder()
        try VersionedStore<[DeviceRecord]>(name: "devices", folder: dir, schemaVersion: 9, signer: key).save([], revision: 1)
        let registry = PersistentDeviceRegistry(folder: dir, key: key)
        #expect(await registry.loadProblem == .newerSchema(found: 9, supported: 1))
        await registry.add(record("iPhone"))
        let header = try String(contentsOf: dir.appendingPathComponent("devices.json"), encoding: .utf8)
        #expect(header.contains("\"schemaVersion\":9"))
    }
}
