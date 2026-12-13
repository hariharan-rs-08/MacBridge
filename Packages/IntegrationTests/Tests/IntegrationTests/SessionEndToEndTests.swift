import AgentServer
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import BridgeTransport
import Foundation
import Network
import Testing
@testable import CompanionSession

/// The Phase 1 secure slice end to end (docs 4.6, 4.7, 5.2, ADR-013): a real
/// AgentServer and a real CompanionSession over mutual TLS on 127.0.0.1.
@Suite("End to end over TLS", .serialized)
struct SessionEndToEndTests {
    // MARK: Pairing

    @Test func pairsShowsTheSameCodeOnBothSidesAndConnects() async throws {
        let agent = try await TestAgent.start()
        let code = await agent.server.pairing.open()
        let shown = Box<String>()
        let mac = try await PairingClient.pair(payload: agent.payload(code: code), identity: TestIdentities.load(.device).identity,
                                               device: Companion.device) { shown.set($0) }
        #expect(shown.get() == agent.desk.seen.first?.comparisonCode, "both screens must show the same code")
        #expect(shown.get()?.count == 6)
        let record = try #require(await agent.registry.device(id: mac.deviceID))
        #expect(record.pin == TestIdentities.load(.device).pin)
        #expect(record.name == "Test iPhone")

        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state == .connected(.wifi) })
        #expect(await session.welcome?.agentID == agent.agentID)
        let capabilities = try await session.request(.capabilitiesList, Empty(), as: CapabilityList.self)
        #expect(capabilities.capabilities.map(\.id) == [.capabilitiesList, .deviceForget, .commandOutcome])

        // Heartbeats keep it alive well past the 1 s timeout.
        try await Task.sleep(for: .seconds(1.5))
        #expect(await session.state == .connected(.wifi))
        #expect(await session.agentClockOffset != nil)
        await session.disconnect()
        await agent.server.stop()
    }

    @Test func wrongCodeIsRefused() async throws {
        let agent = try await TestAgent.start()
        _ = await agent.server.pairing.open()
        await #expect(throws: PairingError.refused(.pairCodeInvalid)) {
            _ = try await PairingClient.pair(payload: agent.payload(code: .random()), identity: TestIdentities.load(.device).identity,
                                             device: Companion.device) { _ in }
        }
        await agent.server.stop()
    }

    @Test func noPairingWindowIsRefused() async throws {
        let agent = try await TestAgent.start()
        await #expect(throws: PairingError.refused(.pairCodeInvalid)) {
            _ = try await PairingClient.pair(payload: agent.payload(code: .random()), identity: TestIdentities.load(.device).identity,
                                             device: Companion.device) { _ in }
        }
        await agent.server.stop()
    }

    @Test func rejectedOnTheMac() async throws {
        let agent = try await TestAgent.start()
        agent.desk.decision = .reject
        let code = await agent.server.pairing.open()
        await #expect(throws: PairingError.refused(.pairRejected)) {
            _ = try await PairingClient.pair(payload: agent.payload(code: code), identity: TestIdentities.load(.device).identity,
                                             device: Companion.device) { _ in }
        }
        #expect(await agent.registry.all().isEmpty)
        await agent.server.stop()
    }

    @Test func aDifferentMacIsDetected() async throws {
        let agent = try await TestAgent.start()
        let code = await agent.server.pairing.open()
        // The QR code names another key: whatever answers at this address isn't that Mac.
        await #expect(throws: PairingError.wrongMac) {
            _ = try await PairingClient.pair(payload: agent.payload(code: code, pin: TestIdentities.load(.stranger).pin),
                                             identity: TestIdentities.load(.device).identity, device: Companion.device) { _ in }
        }
        #expect(agent.desk.seen.isEmpty, "the claim must never reach the agent")
        await agent.server.stop()
    }

    // MARK: Session

    @Test func anUnpairedDeviceEndsUnpaired() async throws {
        let agent = try await TestAgent.start()
        let mac = PairedMac(agentID: agent.agentID, agentName: "Test Mac", agentPin: agent.server.pin, hosts: ["127.0.0.1"],
                            port: agent.port, deviceID: UUID(), grants: [], usbLinkKey: Data())
        let session = Companion.session(mac, identity: TestIdentities.load(.stranger))
        await session.start()
        #expect(await eventually { await session.state == .unpaired })
        await agent.server.stop()
    }

    @Test func reconnectsAfterTheMacRestarts() async throws {
        let registry = InMemoryDeviceRegistry()
        let agentID = UUID()
        let first = try await TestAgent.start(registry: registry, agentID: agentID)
        let mac = try await Companion.pair(with: first)
        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        let firstInstance = await session.welcome?.instanceID

        await first.server.stop(.restarting)
        #expect(await eventually { if case .reconnecting = await session.state { true } else { await session.state == .connecting } })

        let second = try await TestAgent.start(registry: registry, agentID: agentID, port: first.port)
        #expect(await eventually(8) { await session.state.isConnected })
        let secondInstance = await session.welcome?.instanceID
        #expect(firstInstance != nil && secondInstance != nil && firstInstance != secondInstance,
                "a new agent instance (the retry rule in 4.7 depends on this)")
        await session.disconnect()
        await second.server.stop()
    }

    @Test func revokedWhileConnected() async throws {
        let agent = try await TestAgent.start()
        let mac = try await Companion.pair(with: agent)
        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        await agent.server.revoke(mac.deviceID)
        #expect(await eventually { await session.state == .unpaired })
        #expect(await agent.registry.device(id: mac.deviceID)?.revoked == true)

        // And it can't come back.
        let again = Companion.session(mac)
        await again.start()
        #expect(await eventually { await again.state == .unpaired })
        await agent.server.stop()
    }

    @Test func macGoingToSleep() async throws {
        let agent = try await TestAgent.start()
        let mac = try await Companion.pair(with: agent)
        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        await agent.server.stop(.sleeping)
        #expect(await eventually { await session.state == .macUnavailable(.sleeping) })
        await session.disconnect()
    }

    @Test func macIdentityChanged() async throws {
        let first = try await TestAgent.start()
        let mac = try await Companion.pair(with: first)
        await first.server.stop()
        // Same address, different key: a reinstall, or something pretending to be the Mac.
        let impostor = try await TestAgent.start(identity: TestIdentities.load(.stranger), port: first.port)
        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state == .identityChanged })
        await impostor.server.stop()
    }

    @Test func noCommonProtocolVersion() async throws {
        let agent = try await TestAgent.start()
        let mac = try await Companion.pair(with: agent)
        let session = Companion.session(mac, hello: Companion.hello(versions: 5...7))
        await session.start()
        #expect(await eventually { await session.state == .failed(.versionUnsupported) })
        await agent.server.stop()
    }

    @Test func silentMacIsDetectedByHeartbeats() async throws {
        let agent = try await TestAgent.start(heartbeatInterval: 60)   // the agent never sends a heartbeat
        let mac = try await Companion.pair(with: agent)
        let session = Companion.session(mac)
        let sawReconnecting = Task { () -> Bool in
            for await state in session.states { if case .reconnecting = state { return true } }
            return false
        }
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        // Without heartbeats from the agent, the companion gives up after 1 s of silence.
        let detected = await within(4) { await sawReconnecting.value }
        sawReconnecting.cancel()
        #expect(detected)
        await session.disconnect()
        await agent.server.stop()
    }

    // MARK: Pre-authentication rules (docs 4.7 step 3)

    @Test func requestsBeforeHelloCloseTheSession() async throws {
        let agent = try await TestAgent.start()
        let queue = DispatchQueue(label: "test.raw")
        let parameters = BridgeTLS.clientParameters(identity: TestIdentities.load(.stranger).identity, agentPin: agent.server.pin, queue: queue)
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: agent.port)!, using: parameters)
        #expect(await Connector.open(connection, queue: queue, timeout: 3) == .ready)
        let goodbye = Box<GoodbyeReason>()
        let rpc = FramedRPC(framed: NWFramedConnection(connection: connection, queue: queue), onInbound: { message in
            if let reason = message.body(as: Goodbye.self)?.reason { goodbye.set(reason) }
        })
        await rpc.start()
        await #expect(throws: (any Error).self) {
            _ = try await rpc.request(.capabilitiesList, Empty(), timeout: 3)
        }
        #expect(goodbye.get() == .protocolViolation)
        await agent.server.stop()
    }
}

/// True if `operation` returns true within `seconds`.
private func within(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async -> Bool) async -> Bool {
    await withTaskGroup(of: Bool.self) { group in
        group.addTask { await operation() }
        group.addTask { try? await Task.sleep(for: .seconds(seconds)); return false }
        let first = await group.next() ?? false
        group.cancelAll()
        return first
    }
}

final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?
    func set(_ value: T) { lock.withLock { self.value = value } }
    func get() -> T? { lock.withLock { value } }
}

@Suite("Forget this Mac end to end", .serialized)
struct ForgetEndToEndTests {
    @Test func forgetRemovesTheDeviceOnTheMac() async throws {
        let agent = try await TestAgent.start()
        let mac = try await Companion.pair(with: agent)
        let session = Companion.session(mac)
        await session.start()
        #expect(await eventually { await session.state.isConnected })
        await session.forget()
        #expect(await session.state == .idle)
        #expect(await eventually { await agent.registry.device(id: mac.deviceID) == nil })
        await agent.server.stop()
    }
}
