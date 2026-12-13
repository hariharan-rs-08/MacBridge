import AgentHost
import AgentRuntime
import AgentServer
import AgentStore
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import Foundation
import Testing
@testable import CompanionSession

/// The Mac app's model driving real pairing and sessions (UX M3–M5).
@Suite("Mac app flow end to end", .serialized)
@MainActor
struct MacAppFlowTests {
    func controller() -> AgentController {
        AgentController(dependencies: AgentController.Dependencies(
            folder: FileManager.default.temporaryDirectory.appendingPathComponent("flow-\(UUID().uuidString)"),
            identityStore: InMemoryIdentityStore(), identityLabel: "agent",
            storeKey: InMemoryStoreKey(Data(repeating: 8, count: 32)), clock: SystemClock(),
            environment: StaticSessionEnvironment(), audit: InMemoryAuditSink(), agentName: "Flow Mac",
            agentVersion: "0.1.0", port: 0, advertise: false, addresses: { ["192.168.1.20"] }, hardwareUUID: { "HW" }))
    }

    @Test func pairApproveConnectRemove() async throws {
        let mac = controller()
        await mac.start()
        await mac.trustCurrentNetwork()
        let window = try #require(await mac.beginPairing())
        // Loopback isn't a pairing address (FR-02): the test points the parsed link at it.
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]

        let shown = Box<String>()
        let pairing = Task.detached {
            try await PairingClient.pair(payload: payload, identity: TestIdentities.load(.device).identity,
                                         device: Companion.device) { shown.set($0) }
        }
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        let approval = try #require(mac.pendingApprovals.first)
        #expect(mac.pairing == nil, "the QR code closes once its code is used")
        #expect(await eventually { shown.get() == approval.comparisonCode })
        await mac.approve(approval.id)
        let paired = try await pairing.value
        #expect(mac.devices.map(\.record.name) == ["Test iPhone"])

        let session = Companion.session(paired)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        #expect(await eventually { await MainActor.run { mac.devices.first?.connected == true } })
        #expect(mac.holdsActivity, "App Nap is held off while a device is connected (4.17)")

        await mac.remove(paired.deviceID)
        #expect(await eventually { await session.state == .unpaired })
        #expect(mac.devices.isEmpty)
        #expect(await eventually { await MainActor.run { !mac.holdsActivity } })
        await mac.shutDown()
    }

    @Test func pauseTellsDevicesAndResumeLetsThemBack() async throws {
        let mac = controller()
        await mac.start()
        await mac.trustCurrentNetwork()
        let window = try #require(await mac.beginPairing())
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        let pairing = Task.detached {
            try await PairingClient.pair(payload: payload, identity: TestIdentities.load(.device).identity, device: Companion.device) { _ in }
        }
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        await mac.approve(mac.pendingApprovals[0].id)
        var paired = try await pairing.value
        guard case let .on(port) = mac.sharing else { return }
        paired.port = port

        let session = Companion.session(paired)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        await mac.pause()
        #expect(await eventually { await session.state == .macUnavailable(.paused) })
        await mac.resume()
        guard case let .on(newPort) = mac.sharing else { Issue.record("not resumed"); return }
        #expect(newPort == port || newPort > 0)
        await session.disconnect()
        await mac.shutDown()
    }

    @Test func sleepSaysGoodbyeAndWakeServesAgain() async throws {
        let mac = controller()
        await mac.start()
        await mac.trustCurrentNetwork()
        let window = try #require(await mac.beginPairing())
        var payload = try PairingPayload.parse(window.link)
        payload.hosts = ["127.0.0.1"]
        let pairing = Task.detached {
            try await PairingClient.pair(payload: payload, identity: TestIdentities.load(.device).identity, device: Companion.device) { _ in }
        }
        #expect(await eventually { await MainActor.run { !mac.pendingApprovals.isEmpty } })
        await mac.approve(mac.pendingApprovals[0].id)
        let paired = try await pairing.value
        let session = Companion.session(paired)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        await mac.environmentChanged(.willSleep)
        #expect(await eventually { await session.state == .macUnavailable(.sleeping) })
        #expect(mac.sharing == .asleep)
        await mac.environmentChanged(.didWake)
        if case .on = mac.sharing {} else { Issue.record("not serving after wake") }
        await session.disconnect()
        await mac.shutDown()
    }
}
