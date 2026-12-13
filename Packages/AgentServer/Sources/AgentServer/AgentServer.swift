import AgentRuntime
import BridgeCore
import BridgeDiscovery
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
    public var limits = ConnectionLimits()
    /// Publish `_macbridge._tcp` on Bonjour (docs 5.1). Off in most tests.
    public var advertise = true
    /// Listen (and advertise) only on this interface: the trusted network's
    /// (ADR-019). nil: every interface ("Share on every network", tests).
    public var requiredInterface: NWInterface?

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
    public let devices: any DeviceRegistry
    public let pairing: PairingCoordinator
    let identity: SecIdentity
    let clock: any BridgeClock
    let sessions = SessionTable()
    let gate: ConnectionGate
    /// Feature handlers are registered here by the Mac app (docs 3.4).
    public let router: OperationRouter
    public let registry: OperationRegistry
    private let queue = DispatchQueue(label: "macbridge.agent")
    /// Sessions opening and closing, for the Mac app's device list.
    public let events: AsyncStream<ServerEvent>
    let eventSink: AsyncStream<ServerEvent>.Continuation
    private var listener: NWListener?
    private var loopbackListener: NWListener?

    public init(configuration: AgentConfiguration, identity: SecIdentity, registry: any DeviceRegistry,
                pairing: PairingCoordinator, clock: any BridgeClock = SystemClock(),
                operations: OperationRegistry = .v1, audit: any AuditSink = InMemoryAuditSink(),
                environment: any SessionEnvironment = StaticSessionEnvironment()) {
        self.configuration = configuration
        self.identity = identity
        self.devices = registry
        self.registry = operations
        self.router = OperationRouter(registry: operations, clock: clock, audit: audit, environment: environment)
        self.pairing = pairing
        self.clock = clock
        (events, eventSink) = AsyncStream.makeStream(of: ServerEvent.self, bufferingPolicy: .bufferingNewest(64))
        self.gate = ConnectionGate(limits: configuration.limits, clock: clock)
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
        let listener = try makeListener(requiredInterface: configuration.requiredInterface, port: configuration.port,
                                        advertise: configuration.advertise)
        self.listener = listener
        return try await run(listener)
    }

    /// A second listener on 127.0.0.1 for USB pipes (ADR-016, docs 7.4):
    /// they arrive over loopback whatever network the Mac is on, and still
    /// need mutual TLS. Returns its port.
    @discardableResult
    public func startLoopback() async throws -> UInt16 {
        if let port = loopbackListener?.port?.rawValue { return port }
        let listener = try makeListener(localHost: "127.0.0.1", port: 0, advertise: false)
        loopbackListener = listener
        return try await run(listener)
    }

    public var loopbackPort: UInt16? { loopbackListener?.port?.rawValue }
    /// The network listener's port; nil when only loopback (USB) is served.
    public var networkPort: UInt16? { listener?.port?.rawValue }

    private func makeListener(requiredInterface: NWInterface? = nil, localHost: NWEndpoint.Host? = nil, port: UInt16,
                              advertise: Bool) throws -> NWListener {
        let parameters = BridgeTLS.serverParameters(identity: identity, queue: queue)
        parameters.allowLocalEndpointReuse = true
        if let requiredInterface { parameters.requiredInterface = requiredInterface }
        let listener: NWListener
        if let localHost {
            parameters.requiredLocalEndpoint = .hostPort(host: localHost, port: NWEndpoint.Port(rawValue: port) ?? .any)
            listener = try NWListener(using: parameters)
        } else {
            listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
        }
        if advertise {
            let advert = ServiceAdvert(agentID: configuration.agentID, protocolMin: ProtocolVersion.supported.lowerBound,
                                       protocolMax: ProtocolVersion.supported.upperBound)
            listener.service = NWListener.Service(name: configuration.agentName, type: BridgeService.type, txtRecord: advert.txtRecord)
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            // Refused before TLS: addresses outside FR-02, and too many
            // unauthenticated connections (docs 6.11).
            guard let address = Self.address(of: connection), AddressPolicy.acceptsInbound(address) else {
                connection.cancel()
                return
            }
            Task {
                guard await self.gate.admit(address) else {
                    connection.cancel()
                    return
                }
                let session = AgentSession(server: self, connection: connection, address: address, queue: self.queue)
                await self.sessions.add(session)
                await session.run()
                await self.sessions.remove(session.id)
            }
        }
        return listener
    }

    private func run(_ listener: NWListener) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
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
        loopbackListener?.cancel()
        loopbackListener = nil
        for session in await sessions.all() {
            await session.close(goodbye: reason)
        }
    }

    /// Revokes a device: its open sessions close with `goodbye(revoked)` and
    /// it can't open new ones (FR-03).
    public func revoke(_ deviceID: UUID) async {
        await devices.revoke(deviceID)
        for session in await sessions.all() where await session.deviceID == deviceID {
            await session.close(goodbye: .revoked)
        }
    }

    static func address(of connection: NWConnection) -> String? {
        guard case let .hostPort(host, _) = connection.endpoint else { return nil }
        switch host {
        case let .ipv4(address): return "\(address)"
        case let .ipv6(address): return "\(address)"
        case let .name(name, _): return name
        @unknown default: return nil
        }
    }

    /// Devices with an authenticated session open now.
    public func connectedDeviceIDs() async -> Set<UUID> {
        var ids = Set<UUID>()
        for session in await sessions.all() {
            if let id = await session.deviceID { ids.insert(id) }
        }
        return ids
    }

    /// A device's grants changed: its sessions restart so the companion gets
    /// the new capability list and resubscribes with the new grants.
    public func refreshSessions(for deviceID: UUID) async {
        for session in await sessions.all() where await session.deviceID == deviceID {
            await session.close(goodbye: .restarting)
        }
    }

    public func authenticatedSessionCount() async -> Int {
        var count = 0
        for session in await sessions.all() where await session.deviceID != nil { count += 1 }
        return count
    }

    /// What this agent offers this device: the built-in operations plus
    /// every registered handler's.
    func capabilities(for device: DeviceRecord) async -> [CapabilityDescriptor] {
        [
            CapabilityDescriptor(id: .capabilitiesList, permission: nil, availability: .available),
            CapabilityDescriptor(id: .deviceForget, permission: nil, availability: .available),
            CapabilityDescriptor(id: .commandOutcome, permission: nil, availability: .available),
        ] + (await router.capabilities(grants: Set(device.grants)))
    }
}

public enum ServerEvent: Sendable, Equatable {
    case deviceConnected(UUID)
    case deviceDisconnected(UUID)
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
