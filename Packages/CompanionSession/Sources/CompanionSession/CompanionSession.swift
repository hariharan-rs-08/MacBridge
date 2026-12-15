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
    private let usb: USBLink?
    private var usbWatcher: Task<Void, Never>?
    private let queue = DispatchQueue(label: "macbridge.session")

    private var machine: ConnectionMachine
    public private(set) var welcome: Welcome?
    /// Agent clock minus local clock, from heartbeats (docs 4.11).
    public private(set) var agentClockOffset: TimeInterval?
    /// Set when the Mac refused the hello for want of a common protocol version.
    public private(set) var versionRefusal: WireError?

    private var generation = 0
    private var rpc: FramedRPC?
    private var hostIndex = 0
    /// The Mac's Bonjour endpoint while it is being seen (tried first).
    private var discoveredEndpoint: NWEndpoint?
    private var lastReceived: TimeInterval = 0
    private var retryTask: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?

    /// Open subscriptions, kept across reconnects (docs 5.5 resubscribe).
    private struct Subscription {
        let op: OperationID
        let body: any BridgeBody
        let continuation: AsyncStream<IncomingMessage>.Continuation
    }
    private var subscriptions: [UUID: Subscription] = [:]
    /// Wire stream ID (the request ID) -> subscription, for this connection.
    private var streamOwners: [UUID: UUID] = [:]

    public init(mac: PairedMac, identity: SecIdentity, hello: Hello, clock: any BridgeClock = SystemClock(),
                policy: BackoffPolicy = .standard, settings: Settings = Settings(), registry: OperationRegistry = .v1,
                usb: USBLink? = nil) {
        self.registry = registry
        self.usb = usb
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

    public func start() {
        Log.session.notice("Session start: agent \(self.mac.agentID, privacy: .public), \(self.mac.hosts.count, privacy: .public) address(es) on port \(self.mac.port, privacy: .public), USB \(self.usb != nil ? "on" : "off", privacy: .public)")
        watchUSB()
        handle(.start(hasPairedMac: true))
    }

    /// docs 7.6: switch to USB when a pipe appears, and back to Wi-Fi at
    /// once when USB goes away (a transport-switch goodbye skips the backoff).
    private func watchUSB() {
        guard let usb, usbWatcher == nil else { return }
        usbWatcher = Task { [weak self] in
            for await available in usb.changes {
                await self?.usbChanged(available)
            }
        }
    }

    private func usbChanged(_ available: Bool) {
        let state = String(describing: machine.state)
        switch machine.state {
        case .connected(.wifi) where available, .connected(.usb) where !available:
            Log.session.notice("USB \(available ? "available" : "gone", privacy: .public) while \(state, privacy: .public): switching transport")
            handle(.goodbye(.transportSwitch))
        case .reconnecting where available, .failed(.unreachable) where available, .macUnavailable where available:
            Log.session.info("USB available while \(state, privacy: .public): trying now")
            handle(.networkChanged)
        default:
            Log.session.debug("USB \(available ? "available" : "gone", privacy: .public) while \(state, privacy: .public): no change")
        }
    }
    public func disconnect() {
        Log.session.info("Disconnect requested")
        handle(.userDisconnected)
    }
    public func enterBackground() {
        Log.session.info("App went to the background")
        handle(.backgrounded)
    }
    public func enterForeground() {
        Log.session.info("App came to the foreground")
        handle(.foregrounded)
    }
    public func networkChanged() {
        Log.session.info("Network path changed")
        handle(.networkChanged)
    }
    public func retry() {
        Log.session.info("Retry requested by the user")
        handle(.userRetry)
    }

    /// Bonjour saw this Mac (or lost it). Seeing it skips any wait (docs 4.6).
    public func discovered(_ endpoint: NWEndpoint?) {
        let wasUnknown = discoveredEndpoint == nil
        discoveredEndpoint = endpoint
        if wasUnknown != (endpoint == nil) {
            let seen = endpoint.map { "sees the Mac at \($0)" } ?? "lost the Mac"
            Log.session.info("Bonjour \(seen, privacy: .public)")
        }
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
        Log.session.notice("Forgetting this Mac (connected: \(connected, privacy: .public))")
        if connected, let rpc {
            do {
                _ = try await rpc.request(.deviceForget, Empty(), timeout: settings.requestTimeout)
            } catch {
                Log.session.error("device.forget wasn't confirmed by the Mac: \(String(describing: error), privacy: .public)")
            }
        }
        if case .connected = machine.state { handle(.userDisconnected) }
        closeConnection(goodbye: nil)
    }

    /// Runs an operation that may be newer than this build (a widget's
    /// action): succeeds when the Mac answers without an error.
    public func call<B: BridgeBody>(_ op: OperationID, _ body: B, idem: UUID? = nil) async throws(RequestError) {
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
    }

    // MARK: - Subscriptions

    /// A subscription (`metrics.subscribe`, `state.subscribe`): yields the
    /// first answer and then every event. Opened whenever the session is
    /// connected, again after each reconnect; ends when the caller stops
    /// listening (a cancel goes to the Mac).
    public func subscribe<B: BridgeBody>(_ op: OperationID, _ body: B) -> AsyncStream<IncomingMessage> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: IncomingMessage.self, bufferingPolicy: .bufferingNewest(8))
        subscriptions[id] = Subscription(op: op, body: body, continuation: continuation)
        Log.session.debug("Subscribe \(op.rawValue, privacy: .public) (\(id, privacy: .public))")
        continuation.onTermination = { _ in
            Task { await self.unsubscribe(id) }
        }
        if case .connected = machine.state { open(subscription: id) }
        return stream
    }

    private func unsubscribe(_ id: UUID) {
        guard let removed = subscriptions.removeValue(forKey: id) else { return }
        Log.session.debug("Unsubscribe \(removed.op.rawValue, privacy: .public) (\(id, privacy: .public))")
        guard let wire = streamOwners.first(where: { $0.value == id })?.key else { return }
        streamOwners[wire] = nil
        if let rpc {
            Task {
                do {
                    try await rpc.send(Envelope<Empty>.cancel(wire))
                } catch {
                    Log.session.debug("Couldn't send the cancel for \(removed.op.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    private func open(subscription id: UUID) {
        guard let subscription = subscriptions[id], let rpc else { return }
        let wire = UUID()
        streamOwners[wire] = id
        let generation = generation
        let timeout = settings.requestTimeout
        Task {
            let answer = try? await Self.send(subscription.body, op: subscription.op, id: wire, over: rpc, timeout: timeout)
            await self.subscriptionAnswered(id, wire: wire, answer, generation)
        }
    }

    private static func send<B: BridgeBody>(_ body: B, op: OperationID, id: UUID, over rpc: FramedRPC,
                                            timeout: TimeInterval) async throws -> IncomingMessage {
        try await rpc.request(op, body, id: id, timeout: timeout)
    }

    private func subscriptionAnswered(_ id: UUID, wire: UUID, _ answer: IncomingMessage?, _ generation: Int) {
        if answer == nil, generation == self.generation, let op = subscriptions[id]?.op {
            // No answer (timed out or the connection closed): it opens again on the next reconnect.
            Log.session.error("Subscription \(op.rawValue, privacy: .public) got no answer; it stays closed until the next reconnect")
        }
        guard generation == self.generation, let subscription = subscriptions[id], let answer else { return }
        subscription.continuation.yield(answer)
        if let refusal = answer.header.error {
            Log.session.error("Subscription \(subscription.op.rawValue, privacy: .public) refused: \(refusal.code.rawValue, privacy: .public)")
            // Refused (no permission, unknown operation): the caller sees why.
            streamOwners[wire] = nil
            subscriptions[id] = nil
            subscription.continuation.finish()
        }
    }

    private func resubscribeAll() {
        let count = subscriptions.count
        Log.session.info("Resubscribing \(count, privacy: .public) subscription(s)")
        streamOwners = [:]
        for id in subscriptions.keys { open(subscription: id) }
    }

    // MARK: - The machine

    private func handle(_ event: ConnectionEvent) {
        let before = machine.state
        let effects = machine.handle(event, now: clock.now)
        if machine.state != before {
            Self.logTransition(from: before, to: machine.state, on: event)
            stateContinuation.yield(machine.state)
        }
        for effect in effects { perform(effect) }
        if case .connected = machine.state, heartbeatTask == nil { startHeartbeats() }
    }

    private static func logTransition(from before: ConnectionState, to after: ConnectionState, on event: ConnectionEvent) {
        let line = "\(before) -> \(after) (on \(event))"
        switch after {
        case .connected, .failed, .identityChanged, .unpaired, .macUnavailable, .suspended:
            Log.session.notice("State: \(line, privacy: .public)")
        default:
            Log.session.info("State: \(line, privacy: .public)")
        }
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
            Task { try? await rpc?.raiseLimit() }   // FramedRPC logs a failure
        case let .scheduleRetry(delay):
            Log.session.info("Retrying in \(delay, privacy: .public) s")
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
            Log.session.info("Mac unavailable: probing every \(interval, privacy: .public) s")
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
            Log.session.info("Closing the connection (goodbye: \(reason.map { String(describing: $0) } ?? "none", privacy: .public))")
            closeConnection(goodbye: reason)
        case .resubscribe:
            resubscribeAll()
        case .startDiscovery, .stopDiscovery, .sendPairClaim, .awaitPairResult,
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
        // Paired over USB on an untrusted network: no address until Bonjour finds one.
        let endpoint = endpoints.isEmpty ? nil : endpoints[hostIndex % endpoints.count]
        let attempt = hostIndex % max(endpoints.count, 1) + 1
        let endpointCount = endpoints.count
        let observer = PinObserver()
        let agentPin = mac.agentPin
        let parameters = BridgeTLS.clientParameters(identity: identity.identity, agentPin: mac.agentPin, queue: queue) {
            if let pin = $0 { observer.set(pin) }
            if let pin = $0, pin != agentPin { Log.session.error("TLS: the Mac presented a different key than the pinned one") }
        }
        let queue = self.queue
        let timeout = settings.connectTimeout
        let usb = self.usb
        Task {
            // docs 7.6: USB first when the link has an authenticated pipe.
            if let usb, let splice = await usb.prepareSplice(), let port = NWEndpoint.Port(rawValue: splice.port) {
                Log.session.info("Connecting over USB (splice port \(splice.port, privacy: .public))")
                let connection = NWConnection(to: .hostPort(host: "127.0.0.1", port: port), using: parameters)
                let opening = Task { await Connector.open(connection, queue: queue, timeout: timeout) }
                // The splice accepts only this client: tell it our local port.
                for _ in 0..<300 {
                    if case let .hostPort(_, local)? = connection.currentPath?.localEndpoint {
                        splice.admit(clientPort: local.rawValue)
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                if connection.currentPath?.localEndpoint == nil {
                    Log.session.error("USB: the TLS client's local port never appeared; the splice can't admit it")
                }
                let outcome = await opening.value
                await self.connectionOpened(outcome, connection, observer, generation, kind: .usb)
                return
            }
            guard let endpoint else {
                Log.session.info("No Wi-Fi address known for this Mac yet (paired over USB); waiting for USB or Bonjour")
                await self.connectionOpened(.failed, nil, observer, generation, kind: .wifi)
                return
            }
            Log.session.info("Connecting over Wi-Fi to \(String(describing: endpoint), privacy: .public) (address \(attempt, privacy: .public) of \(endpointCount, privacy: .public))")
            let connection = NWConnection(to: endpoint, using: parameters)
            let outcome = await Connector.open(connection, queue: queue, timeout: timeout)
            await self.connectionOpened(outcome, connection, observer, generation, kind: .wifi)
        }
    }

    private func connectionOpened(_ outcome: Connector.Outcome, _ connection: NWConnection?, _ observer: PinObserver, _ generation: Int,
                                  kind: TransportKind) async {
        guard generation == self.generation else {
            Log.session.debug("Ignoring a \(kind.rawValue, privacy: .public) connection from an older attempt")
            connection?.cancel()
            return
        }
        guard outcome == .ready, let connection else {
            if let seen = observer.get(SPKIPin.self), seen != mac.agentPin {
                Log.session.error("Connect over \(kind.rawValue, privacy: .public) failed: the Mac's key doesn't match the pinned key")
                handle(.agentKeyMismatch)
            } else {
                let target = connection.map { String(describing: $0.endpoint) } ?? "no known address"
                Log.session.error("Connect over \(kind.rawValue, privacy: .public) to \(target, privacy: .public) failed; the next attempt tries the next address")
                hostIndex += 1            // try the next address next time
                handle(.transportFailed)
            }
            return
        }
        Log.session.notice("Transport up over \(kind.rawValue, privacy: .public) (\(String(describing: connection.endpoint), privacy: .public)); sending hello")
        let rpc = FramedRPC(
            framed: NWFramedConnection(connection: connection, queue: queue),
            registry: registry,
            onInbound: { message in await self.inbound(message, generation) },
            onEnded: { await self.ended(generation) }
        )
        self.rpc = rpc
        await rpc.start()
        // TLS has already checked the Mac's key against the pinned one, so
        // the 4 KiB pre-authentication cap (which protects the Mac from
        // unknown devices) isn't needed on this side. A Mac with many
        // capabilities sends a welcome larger than 4 KiB.
        try? await rpc.raiseLimit()                   // FramedRPC logs a failure
        guard generation == self.generation else {
            Log.session.debug("Connection replaced while raising its frame limit; closing it")
            await rpc.close()
            return
        }
        lastReceived = clock.now
        handle(.transportUp(kind))
        handle(.tlsEstablished)
    }

    private func sendHello(_ generation: Int) async {
        guard generation == self.generation, let rpc else { return }
        let message: IncomingMessage
        do {
            message = try await rpc.request(.sessionHello, hello, timeout: settings.requestTimeout)
        } catch {
            Log.session.error("Hello failed: \(String(describing: error), privacy: .public)")
            if generation == self.generation { handle(.connectionLost) }
            return
        }
        guard generation == self.generation else { return }
        if let error = message.header.error {
            Log.session.error("The Mac refused the hello: \(error.code.rawValue, privacy: .public)")
            switch error.code {
            case .deviceUnknown, .deviceRevoked: handle(.deviceUnknownOrRevoked)
            case .versionUnsupported:
                versionRefusal = error
                handle(.versionUnsupported)
            default: handle(.connectionLost)
            }
            return
        }
        guard let welcome = message.body(as: Welcome.self), welcome.agentID == mac.agentID else {
            Log.session.error("Hello answered with no welcome or a different agent ID; dropping the connection")
            handle(.connectionLost)
            return
        }
        Log.session.notice("Hello accepted: Mac app \(welcome.agentVersion, privacy: .public), protocol \(welcome.protocolVersion, privacy: .public), \(welcome.capabilities.count, privacy: .public) capabilities")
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
            if let goodbye = message.body(as: Goodbye.self) {
                Log.session.notice("The Mac said goodbye: \(String(describing: goodbye.reason), privacy: .public)")
                handle(.goodbye(goodbye.reason))
            }
        case .event:
            if let wire = message.header.stream, let owner = streamOwners[wire] {
                subscriptions[owner]?.continuation.yield(message)
            }
        default:
            break
        }
    }

    private func ended(_ generation: Int) {
        guard generation == self.generation else { return }
        Log.session.notice("Connection lost (closed or failed)")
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
            let silence = settings.heartbeatTimeout
            Log.session.error("Nothing from the Mac for \(silence, privacy: .public) s: connection lost")
            handle(.connectionLost)
            return false
        }
        do {
            try await rpc.send(Envelope.heartbeat())
        } catch {
            Log.session.debug("Heartbeat send failed: \(String(describing: error), privacy: .public)")
        }
        return true
    }
}

struct IdentityBox: @unchecked Sendable {
    let identity: SecIdentity
    init(_ identity: SecIdentity) { self.identity = identity }
}
