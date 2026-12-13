import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTransport
import Foundation
import Network
import Security

/// Companion-only connection code (docs 3.2): pairing and the live session.
public enum CompanionSessionModule {
    public static let name = "CompanionSession"
}

/// The live session with one paired Mac (docs 4.6, 5.5): runs
/// `ConnectionMachine` and performs its effects over real connections:
/// mutual TLS with the agent pinned, `session.hello`, the frame-limit raise,
/// heartbeats, goodbyes, retries with backoff and the slow probe.
public actor CompanionSession {
    public struct Settings: Sendable {
        public var heartbeatInterval: TimeInterval = 10
        public var heartbeatTimeout: TimeInterval = 30
        public var requestTimeout: TimeInterval = 15
        public var connectTimeout: TimeInterval = 10
        public init() {}
    }

    public enum RequestError: Error, Sendable, Equatable {
        case notConnected
        case refused(WireError)
        case unexpectedResponse
        case timedOut
    }

    public nonisolated let mac: PairedMac
    public nonisolated let states: AsyncStream<ConnectionState>
    private let stateContinuation: AsyncStream<ConnectionState>.Continuation
    private let identity: IdentityBox
    private let hello: Hello
    private let clock: any BridgeClock
    private let settings: Settings
    private let registry: OperationRegistry
    private let queue = DispatchQueue(label: "macbridge.session")

    private var machine: ConnectionMachine
    public private(set) var welcome: Welcome?
    /// Agent clock minus local clock, from heartbeats (docs 4.11).
    public private(set) var agentClockOffset: TimeInterval?

    private var generation = 0
    private var rpc: FramedRPC?
    private var hostIndex = 0
    /// The Mac's Bonjour endpoint while it is being seen (tried first).
    private var discoveredEndpoint: NWEndpoint?
    private var lastReceived: TimeInterval = 0
    private var retryTask: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?

    public init(mac: PairedMac, identity: SecIdentity, hello: Hello, clock: any BridgeClock = SystemClock(),
                policy: BackoffPolicy = .standard, settings: Settings = Settings(), registry: OperationRegistry = .v1) {
        self.registry = registry
        self.mac = mac
        self.identity = IdentityBox(identity)
        self.hello = hello
        self.clock = clock
        self.settings = settings
        self.machine = ConnectionMachine(policy: policy)
        (states, stateContinuation) = AsyncStream.makeStream(of: ConnectionState.self, bufferingPolicy: .unbounded)
    }

    public var state: ConnectionState { machine.state }

    // MARK: - Commands from the app

    public func start() { handle(.start(hasPairedMac: true)) }
    public func disconnect() { handle(.userDisconnected) }
    public func enterBackground() { handle(.backgrounded) }
    public func enterForeground() { handle(.foregrounded) }
    public func networkChanged() { handle(.networkChanged) }
    public func retry() { handle(.userRetry) }

    /// Bonjour saw this Mac (or lost it). Seeing it skips any wait (docs 4.6).
    public func discovered(_ endpoint: NWEndpoint?) {
        let wasUnknown = discoveredEndpoint == nil
        discoveredEndpoint = endpoint
        guard endpoint != nil, wasUnknown else { return }
        switch machine.state {
        case .reconnecting: handle(.networkChanged)
        case .failed(.unreachable), .macUnavailable: handle(.macReappeared)
        default: break
        }
    }

    /// One request on the authenticated session.
    public func request<B: BridgeBody, R: BridgeBody>(_ op: OperationID, _ body: B, as type: R.Type,
                                                      idem: UUID? = nil) async throws(RequestError) -> R {
        guard case .connected = machine.state, let rpc else { throw .notConnected }
        let message: IncomingMessage
        do {
            message = try await rpc.request(op, body, idem: idem, timeout: settings.requestTimeout)
        } catch is RequestTimedOut {
            throw .timedOut
        } catch {
            throw .notConnected
        }
        if let error = message.header.error { throw .refused(error) }
        guard let result = message.body(as: R.self) else { throw .unexpectedResponse }
        return result
    }

    /// "Forget this Mac" (UX I8/M5): tells the Mac to remove this device when
    /// connected, then disconnects. The app deletes the credentials.
    public func forget() async {
        let rpc = self.rpc
        let connected = if case .connected = machine.state { true } else { false }
        // The Mac closes the connection right after answering; ignore that
        // close so it doesn't look like a lost connection.
        generation += 1
        heartbeatTask?.cancel()
        heartbeatTask = nil
        if connected, let rpc {
            _ = try? await rpc.request(.deviceForget, Empty(), timeout: settings.requestTimeout)
        }
        if case .connected = machine.state { handle(.userDisconnected) }
        closeConnection(goodbye: nil)
    }

    // MARK: - The machine

    private func handle(_ event: ConnectionEvent) {
        let before = machine.state
        let effects = machine.handle(event, now: clock.now)
        if machine.state != before {
            stateContinuation.yield(machine.state)
        }
        for effect in effects { perform(effect) }
        if case .connected = machine.state, heartbeatTask == nil { startHeartbeats() }
    }

    private func perform(_ effect: ConnectionEffect) {
        switch effect {
        case .openConnection:
            open()
        case .sendHello:
            let generation = generation
            Task { await self.sendHello(generation) }
        case .raiseFrameLimit:
            let rpc = rpc
            Task { try? await rpc?.raiseLimit() }
        case let .scheduleRetry(delay):
            retryTask?.cancel()
            retryTask = Task { [clock] in
                try? await clock.sleep(for: delay)
                guard !Task.isCancelled else { return }
                await self.handle(.retryDue)
            }
        case .cancelRetry:
            retryTask?.cancel()
            retryTask = nil
        case let .startSlowProbe(interval):
            probeTask?.cancel()
            probeTask = Task { [clock] in
                try? await clock.sleep(for: interval)
                guard !Task.isCancelled else { return }
                await self.handle(.macReappeared)
            }
        case .stopSlowProbe:
            probeTask?.cancel()
            probeTask = nil
        case let .closeConnection(reason):
            closeConnection(goodbye: reason)
        case .resubscribe, .startDiscovery, .stopDiscovery, .sendPairClaim, .awaitPairResult,
             .deleteCredentials, .showIdentityWarning:
            // Pairing runs in PairingClient; credentials and screens belong to
            // the app, which follows `states` (Unpaired, IdentityChanged).
            break
        }
    }

    // MARK: - Connection

    private func open() {
        generation += 1
        let generation = generation
        let endpoints = (discoveredEndpoint.map { [$0] } ?? [])
            + mac.hosts.map { NWEndpoint.hostPort(host: NWEndpoint.Host($0), port: NWEndpoint.Port(rawValue: mac.port)!) }
        let endpoint = endpoints[hostIndex % max(endpoints.count, 1)]
        let observer = PinObserver()
        let parameters = BridgeTLS.clientParameters(identity: identity.identity, agentPin: mac.agentPin, queue: queue) {
            if let pin = $0 { observer.set(pin) }
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        let queue = self.queue
        let timeout = settings.connectTimeout
        Task {
            let outcome = await Connector.open(connection, queue: queue, timeout: timeout)
            await self.connectionOpened(outcome, connection, observer, generation)
        }
    }

    private func connectionOpened(_ outcome: Connector.Outcome, _ connection: NWConnection, _ observer: PinObserver, _ generation: Int) async {
        guard generation == self.generation else {
            connection.cancel()
            return
        }
        guard outcome == .ready else {
            if let seen = observer.get(SPKIPin.self), seen != mac.agentPin {
                handle(.agentKeyMismatch)
            } else {
                hostIndex += 1            // try the next address next time
                handle(.transportFailed)
            }
            return
        }
        let rpc = FramedRPC(
            framed: NWFramedConnection(connection: connection, queue: queue),
            registry: registry,
            onInbound: { message in await self.inbound(message, generation) },
            onEnded: { await self.ended(generation) }
        )
        self.rpc = rpc
        await rpc.start()
        lastReceived = clock.now
        handle(.transportUp(.wifi))
        handle(.tlsEstablished)
    }

    private func sendHello(_ generation: Int) async {
        guard generation == self.generation, let rpc else { return }
        let message: IncomingMessage
        do {
            message = try await rpc.request(.sessionHello, hello, timeout: settings.requestTimeout)
        } catch {
            if generation == self.generation { handle(.connectionLost) }
            return
        }
        guard generation == self.generation else { return }
        if let error = message.header.error {
            switch error.code {
            case .deviceUnknown, .deviceRevoked: handle(.deviceUnknownOrRevoked)
            case .versionUnsupported: handle(.versionUnsupported)
            default: handle(.connectionLost)
            }
            return
        }
        guard let welcome = message.body(as: Welcome.self), welcome.agentID == mac.agentID else {
            handle(.connectionLost)
            return
        }
        self.welcome = welcome
        lastReceived = clock.now
        handle(.helloAccepted)
    }

    private func inbound(_ message: IncomingMessage, _ generation: Int) {
        guard generation == self.generation else { return }
        lastReceived = clock.now
        switch message.header.kind {
        case .heartbeat:
            if let agentTime = message.body(as: Heartbeat.self)?.agentTime {
                agentClockOffset = agentTime.timeIntervalSinceNow
            }
        case .goodbye:
            if let goodbye = message.body(as: Goodbye.self) { handle(.goodbye(goodbye.reason)) }
        default:
            break   // events arrive with subscriptions (Phase 2)
        }
    }

    private func ended(_ generation: Int) {
        guard generation == self.generation else { return }
        handle(.connectionLost)
    }

    private func closeConnection(goodbye reason: GoodbyeReason?) {
        generation += 1                   // late callbacks from this connection are ignored
        heartbeatTask?.cancel()
        heartbeatTask = nil
        guard let rpc else { return }
        self.rpc = nil
        Task {
            if let reason { try? await rpc.send(Envelope.goodbye(reason)) }
            await rpc.close()
        }
    }

    private func startHeartbeats() {
        let generation = generation
        let interval = settings.heartbeatInterval
        heartbeatTask = Task { [clock] in
            while !Task.isCancelled {
                try? await clock.sleep(for: interval)
                guard !Task.isCancelled, await self.heartbeatTick(generation) else { return }
            }
        }
    }

    /// Sends a heartbeat; reports the connection lost after `heartbeatTimeout` of silence.
    private func heartbeatTick(_ generation: Int) async -> Bool {
        guard generation == self.generation, let rpc else { return false }
        if clock.now - lastReceived > settings.heartbeatTimeout {
            handle(.connectionLost)
            return false
        }
        try? await rpc.send(Envelope.heartbeat())
        return true
    }
}

struct IdentityBox: @unchecked Sendable {
    let identity: SecIdentity
    init(_ identity: SecIdentity) { self.identity = identity }
}
