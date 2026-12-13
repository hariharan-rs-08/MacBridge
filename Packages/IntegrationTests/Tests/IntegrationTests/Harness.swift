import AgentServer
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import CompanionSession
import Foundation

/// What the Mac user does when the approval window appears (UX M4).
final class ApprovalDesk: @unchecked Sendable {
    enum Decision { case approve, reject, ignore }
    private let lock = NSLock()
    private var _seen: [PendingApproval] = []
    var coordinator: PairingCoordinator?
    var decision: Decision = .approve

    var seen: [PendingApproval] { lock.withLock { _seen } }

    func handle(_ approval: PendingApproval) {
        lock.withLock { _seen.append(approval) }
        guard let coordinator else { return }
        switch decision {
        case .approve: Task { await coordinator.approve(approval.id) }
        case .reject: Task { await coordinator.reject(approval.id) }
        case .ignore: break
        }
    }
}

/// An agent with short timings so failures show up in seconds.
struct TestAgent {
    let server: AgentServer
    let port: UInt16
    let desk: ApprovalDesk
    let registry: InMemoryDeviceRegistry
    let agentID: UUID

    static func start(identity: TestIdentity = TestIdentities.load(.agent), registry: InMemoryDeviceRegistry = InMemoryDeviceRegistry(),
                      agentID: UUID = UUID(), port: UInt16 = 0, heartbeatInterval: TimeInterval = 0.2,
                      advertiseAs name: String? = nil, operations: OperationRegistry = .v1) async throws -> TestAgent {
        let desk = ApprovalDesk()
        let coordinator = PairingCoordinator(agentID: agentID, agentPin: identity.pin, registry: registry) { desk.handle($0) }
        desk.coordinator = coordinator
        var configuration = AgentConfiguration(agentID: agentID, agentName: name ?? "Test Mac", agentVersion: "0.1.0")
        configuration.port = port
        configuration.advertise = name != nil
        configuration.heartbeatInterval = heartbeatInterval
        configuration.heartbeatTimeout = 1
        configuration.preAuthTimeout = 2
        let server = AgentServer(configuration: configuration, identity: identity.identity, registry: registry, pairing: coordinator,
                                 operations: operations)
        let bound = try await server.start()
        return TestAgent(server: server, port: bound, desk: desk, registry: registry, agentID: agentID)
    }

    /// The pairing link the Mac's QR code would show (loopback for tests).
    func payload(code: PairingCode, pin: SPKIPin? = nil) -> PairingPayload {
        PairingPayload(macName: "Test Mac", agentID: agentID, agentPin: pin ?? server.pin, hosts: ["127.0.0.1"], port: port, code: code)
    }
}

enum Companion {
    static let device = DeviceInfo(name: "Test iPhone", platform: "iOS", model: "iPhone18,2")

    static let fastPolicy = BackoffPolicy(base: 0.05, multiplier: 2, cap: 0.2, failureWindow: 4, slowProbeInterval: 0.3)

    static var fastSettings: CompanionSession.Settings {
        var settings = CompanionSession.Settings()
        settings.heartbeatInterval = 0.2
        settings.heartbeatTimeout = 1
        settings.requestTimeout = 3
        settings.connectTimeout = 2
        return settings
    }

    static func hello(versions: ClosedRange<Int> = ProtocolVersion.supported) -> Hello {
        Hello(protocolVersions: VersionRange(versions), primitives: ["stack", "text", "value"], locale: "en_IN", appVersion: "0.1.0")
    }

    static func session(_ mac: PairedMac, identity: TestIdentity = TestIdentities.load(.device),
                        hello: Hello = Companion.hello(), operations: OperationRegistry = .v1) -> CompanionSession {
        CompanionSession(mac: mac, identity: identity.identity, hello: hello, policy: fastPolicy, settings: fastSettings,
                         registry: operations)
    }

    /// Pairs the device identity with `agent` (auto-approved).
    static func pair(with agent: TestAgent) async throws -> PairedMac {
        let code = await agent.server.pairing.open()
        return try await PairingClient.pair(payload: agent.payload(code: code), identity: TestIdentities.load(.device).identity,
                                            device: device) { _ in }
    }
}

/// Polls until `condition` holds or `timeout` passes.
func eventually(_ timeout: TimeInterval = 5, _ condition: @Sendable () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

extension ConnectionState {
    var isConnected: Bool { if case .connected = self { true } else { false } }
}
