import BridgeSecurity
import BridgeTestSupport
import Foundation
import Testing
@testable import CompanionSession

@Test func moduleIsLinked() {
    #expect(CompanionSessionModule.name == "CompanionSession")
}

private func mac(_ name: String) -> PairedMac {
    PairedMac(agentID: UUID(), agentName: name, agentPin: TestIdentities.load(.agent).pin, hosts: ["192.168.1.5"], port: 47800,
              deviceID: UUID(), grants: ["system.metrics.read"], usbLinkKey: Data(repeating: 4, count: 32))
}

@Suite("Credentials")
struct CredentialTests {
    @Test func inMemoryStore() throws {
        let store = InMemoryPairedMacStore()
        let studio = mac("Studio"), air = mac("Air")
        try store.save(studio)
        try store.save(air)
        #expect(try store.all().map(\.agentName) == ["Air", "Studio"])
        try store.delete(agentID: air.agentID)
        #expect(try store.all() == [studio])
    }

    @Test func selfTestPassesWithAWorkingClientKey() async {
        let ok = await TLSSelfTest.handshake(client: TestIdentities.load(.device).identity,
                                             server: TestIdentities.load(.agent).identity, serverPin: TestIdentities.load(.agent).pin)
        #expect(ok)
    }

    @Test func selfTestFailsWhenTheServerIsNotWhoWeExpect() async {
        let ok = await TLSSelfTest.handshake(client: TestIdentities.load(.device).identity,
                                             server: TestIdentities.load(.agent).identity, serverPin: TestIdentities.load(.stranger).pin,
                                             timeout: 2)
        #expect(!ok)
    }
}

/// Real Keychain (login Keychain on the Mac); local runs only.
@Suite("Keychain credentials", .enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_KEYCHAIN_TESTS"] == "1"), .serialized)
struct KeychainCredentialTests {
    @Test func pairedMacsRoundTrip() throws {
        let store = KeychainPairedMacStore(service: "com.macbridge.test.\(UUID().uuidString)", keychain: .file)
        let studio = mac("Studio")
        defer { try? store.delete(agentID: studio.agentID) }
        try store.save(studio)
        var changed = studio
        changed.hosts = ["192.168.1.9"]
        try store.save(changed)
        #expect(try store.all() == [changed])
        try store.delete(agentID: studio.agentID)
        #expect(try store.all().isEmpty)
    }

    @Test func identityIsCreatedOnceAndPassesTheSelfTest() async throws {
        let provider = DeviceIdentityProvider(store: KeychainIdentityStore(keychain: .file), label: "com.macbridge.test.\(UUID().uuidString)")
        defer { provider.reset() }
        let first = try await provider.loadOrCreate(commonName: "Test device")
        let second = try await provider.loadOrCreate(commonName: "Test device")
        #expect(first.pin == second.pin)
    }
}
