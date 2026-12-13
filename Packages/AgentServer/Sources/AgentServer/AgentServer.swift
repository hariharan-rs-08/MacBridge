import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTransport
import Foundation
import Network
import Security

/// Sessions, router, device registry and authorization (docs 3.4).
public enum AgentServerModule {
    public static let name = "AgentServer"
}

public struct AgentConfiguration: Sendable {
    public var agentID: UUID
    public var agentName: String
    public var agentVersion: String
    /// 0 picks a free port (tests); the product uses 47800 (docs 7.2).
    public var port: UInt16 = 47800
    public var maxSessions = 8
    public var heartbeatInterval: TimeInterval = 10
    public var heartbeatTimeout: TimeInterval = 30
    /// Unauthenticated sessions must finish `session.hello` (or be waiting on
    /// `pair.result`) within this time (docs 6.11).
    public var preAuthTimeout: TimeInterval = 10

    public init(agentID: UUID, agentName: String, agentVersion: String) {
        self.agentID = agentID
        self.agentName = agentName
        self.agentVersion = agentVersion
    }
}

/// The agent's listener and its sessions (docs 4.7, 6.5, 6.11). Mutual TLS
/// through `BridgeTLS`, framing through `BridgeFramer`, messages through
/// `OperationRegistry.v1`.
public final class AgentServer: @unchecked Sendable {
    public let configuration: AgentConfiguration
    public let instanceID = UUID()          // new on every start (docs 4.7 retry rule)
    public let pin: SPKIPin
    public let registry: any DeviceRegistry
    public let pairing: PairingCoordinator
    let identity: SecIdentity
    let clock: any BridgeClock
    let sessions = SessionTable()
    private let queue = DispatchQueue(label: "macbridge.agent")
    private var listener: NWListener?

    public init(configuration: AgentConfiguration, identity: SecIdentity, registry: any DeviceRegistry,
                pairing: PairingCoordinator, clock: any BridgeClock = SystemClock()) {
        self.configuration = configuration
        self.identity = identity
        self.registry = registry
        self.pairing = pairing
        self.clock = clock
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        guard let certificate, let pin = SPKIPin(certificate: certificate) else {
            preconditionFailure("the agent identity must be a P-256 certificate")
        }
        self.pin = pin
    }

    /// Starts listening; returns the port.
    @discardableResult
    public func start() async throws -> UInt16 {
        let parameters = BridgeTLS.serverParameters(identity: identity, queue: queue)
        parameters.allowLocalEndpointReuse = true
        let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: configuration.port) ?? .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            let session = AgentSession(server: self, connection: connection, queue: self.queue)
            Task {
                await self.sessions.add(session)
                await session.run()
                await self.sessions.remove(session.id)
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: once.run { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case let .failed(error): once.run { continuation.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Planned stop: every session gets a goodbye first (FR-01).
    public func stop(_ reason: GoodbyeReason = .restarting) async {
        listener?.cancel()
        listener = nil
        for session in await sessions.all() {
            await session.close(goodbye: reason)
        }
    }

    /// Revokes a device: its open sessions close with `goodbye(revoked)` and
    /// it can't open new ones (FR-03).
    public func revoke(_ deviceID: UUID) async {
        await registry.revoke(deviceID)
        for session in await sessions.all() where await session.deviceID == deviceID {
            await session.close(goodbye: .revoked)
        }
    }

    public func authenticatedSessionCount() async -> Int {
        var count = 0
        for session in await sessions.all() where await session.deviceID != nil { count += 1 }
        return count
    }

    /// What this agent offers in protocol v1 (grows with each phase).
    func capabilities(for device: DeviceRecord) -> [CapabilityDescriptor] {
        [
            CapabilityDescriptor(id: .capabilitiesList, permission: nil, availability: .available),
            CapabilityDescriptor(id: .deviceForget, permission: nil, availability: .available),
        ]
    }
}

actor SessionTable {
    private var sessions: [UUID: AgentSession] = [:]
    func add(_ session: AgentSession) { sessions[session.id] = session }
    func remove(_ id: UUID) { sessions[id] = nil }
    func all() -> [AgentSession] { Array(sessions.values) }
}

final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}
