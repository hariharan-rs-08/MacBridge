import AgentRuntime
import BridgeCore
import BridgeProtocol
import BridgeSecurity
import BridgeTransport
import Foundation
import Network

/// One connected peer (docs 4.7). Before `session.hello` succeeds it may only
/// send `pair.claim`, `pair.result` and `session.hello`; anything else closes
/// the session.
actor AgentSession {
    nonisolated let id = UUID()
    /// The peer's address, for the per-address limits (docs 6.11).
    nonisolated let address: String
    private let server: AgentServer
    private var holdsPreAuthSlot = true
    private let connection: NWConnection
    private let framed: NWFramedConnection
    private(set) var device: DeviceRecord?
    private var waitingForPairResult = false
    private var lastReceived: TimeInterval
    private var closed = false
    private var timers: [Task<Void, Never>] = []
    /// Open subscriptions by request ID (the stream ID on the wire).
    private var streams: [UUID: Task<Void, Never>] = [:]
    /// Most subscriptions a session may hold at once.
    private static let maxStreams = 16
    /// Sends waiting for the network. A client that stops reading makes this
    /// grow; past the limit the session is closed as too slow (docs 4.8).
    private var pendingSends = 0
    static let maxPendingSends = 256

    private static let preAuthOperations: Set<OperationID> = [.pairClaim, .pairResult, .sessionHello]

    init(server: AgentServer, connection: NWConnection, address: String, queue: DispatchQueue) {
        self.server = server
        self.address = address
        self.connection = connection
        self.framed = NWFramedConnection(connection: connection, queue: queue)
        self.lastReceived = server.clock.now
    }

    var deviceID: UUID? { device?.id }

    func run() async {
        let preAuthTimeout = server.configuration.preAuthTimeout
        timers.append(Task { [clock = server.clock] in
            try? await clock.sleep(for: preAuthTimeout)
            await self.closeIfStillUnauthenticated()
        })
        do {
            for try await frame in framed.frames {
                await handle(frame)
                if closed { break }
            }
        } catch {}
        await close(goodbye: nil)
        await releasePreAuthSlot()
    }

    /// Frees this connection's place among the unauthenticated ones (once).
    private func releasePreAuthSlot() async {
        guard holdsPreAuthSlot else { return }
        holdsPreAuthSlot = false
        await server.gate.release(address)
    }

    func close(goodbye reason: GoodbyeReason?) async {
        guard !closed else { return }
        closed = true
        for timer in timers { timer.cancel() }
        for stream in streams.values { stream.cancel() }
        streams = [:]
        if let id = device?.id { server.eventSink.yield(.deviceDisconnected(id)) }
        if let reason {
            try? await send(Envelope.goodbye(reason))
        }
        framed.close()
    }

    // MARK: - Frames

    private func handle(_ frame: Data) async {
        lastReceived = server.clock.now
        let message: IncomingMessage
        do {
            message = try server.registry.decode(frame)
        } catch {
            await refuse(error)
            return
        }
        switch message.header.kind {
        case .heartbeat:
            return
        case .cancel:
            // Ends a subscription (docs 4.2); unknown IDs are ignored.
            if let id = message.header.re { streams.removeValue(forKey: id)?.cancel() }
        case .goodbye:
            await close(goodbye: nil)
        case .response, .event:
            await close(goodbye: .protocolViolation)     // the agent never asks the companion
        case .request:
            await request(message)
        }
    }

    private func refuse(_ error: ProtocolError) async {
        switch error {
        case let .unknownOperation(op, requestID) where device != nil:
            await sendError(op: op, re: requestID, WireError(code: error.code, message: "Unknown operation \(op)."))
        case let .invalidBody(op, requestID?, detail) where device != nil:
            await sendError(op: op ?? "unknown", re: requestID, WireError(code: error.code, message: "Invalid request: \(detail)"))
        default:
            // Before authentication every protocol error closes the session.
            await close(goodbye: .protocolViolation)
        }
    }

    private func request(_ message: IncomingMessage) async {
        let header = message.header
        guard let op = header.op else { return }
        if device == nil, !Self.preAuthOperations.contains(op) {
            await close(goodbye: .protocolViolation)
            return
        }
        switch op {
        case .pairClaim: await pairClaim(header, message.body(as: PairClaim.self))
        case .pairResult: pairResult(header)
        case .sessionHello: await hello(header, message.body(as: Hello.self))
        case .capabilitiesList:
            guard let device = await currentDevice() else { return }
            await respond(header, CapabilityList(capabilities: await server.capabilities(for: device)))
        case .commandOutcome:
            guard let device = await currentDevice(), let query = message.body(as: CommandOutcomeQuery.self) else { return }
            await respond(header, await server.router.outcome(deviceID: device.id, idem: query.idem))
        case .deviceForget:
            guard let device else { return }
            await server.devices.remove(device.id)
            await respond(header, Empty())
            await close(goodbye: nil)
        default:
            // 4.7 step 4: the device is looked up again, so revocation and
            // grant changes apply to the very next request.
            guard let device = await currentDevice() else { return }
            let outcome = await server.router.route(message, deviceID: device.id, grants: Set(device.grants),
                                                    instanceID: server.instanceID)
            switch outcome {
            case let .body(body): await respondAny(header, body)
            case let .error(error): await sendError(op: op, re: header.id, error)
            case let .stream(stream): await open(stream, for: header)
            }
        }
    }

    /// Answers a subscription and pumps its events. Each event is the newest
    /// state (the handler's stream keeps only the newest), so a slow client
    /// skips values instead of building a backlog; `seq` shows the skips.
    private func open(_ stream: OperationStream, for header: EnvelopeHeader) async {
        guard let op = header.op else { return }
        guard streams.count < Self.maxStreams else {
            await sendError(op: op, re: header.id, WireError(code: .rateLimited, message: "Too many open subscriptions.", retryable: true))
            return
        }
        await respondAny(header, stream.first)
        let id = header.id
        streams[id]?.cancel()
        streams[id] = Task {
            var seq: UInt64 = 0
            for await body in stream.events {
                guard !Task.isCancelled else { break }
                seq += 1
                await self.sendEvent(op: op, stream: id, seq: seq, body)
            }
        }
    }

    private func sendEvent(op: OperationID, stream: UUID, seq: UInt64, _ body: any BridgeBody) async {
        await sendEventTyped(op: op, stream: stream, seq: seq, body)
    }

    private func sendEventTyped<B: BridgeBody>(op: OperationID, stream: UUID, seq: UInt64, _ body: B) async {
        try? await send(Envelope.event(op, stream: stream, seq: seq, body))
    }

    /// The device's current record, or nil (and the session closed) if it
    /// was revoked or removed meanwhile.
    private func currentDevice() async -> DeviceRecord? {
        guard let id = device?.id, let record = await server.devices.device(id: id), !record.revoked else {
            await close(goodbye: .revoked)
            return nil
        }
        device = record
        return record
    }

    // MARK: - Pairing

    private func pairClaim(_ header: EnvelopeHeader, _ claim: PairClaim?) async {
        guard device == nil, let claim, let pin = BridgeTLS.peerPin(of: connection) else {
            await close(goodbye: .protocolViolation)
            return
        }
        guard await server.gate.allowClaim(from: address) else {
            await sendError(op: .pairClaim, re: header.id, WireError(code: .rateLimited, message: "Too many pairing attempts. Wait a minute and try again."))
            return
        }
        do {
            let approval = try await server.pairing.claim(claim, devicePin: pin)
            let timeout = Int(await server.pairing.approvalTimeout)
            await respond(header, PairPending(comparisonCode: approval.comparisonCode, approvalTimeoutSeconds: timeout))
        } catch let failure as PairingFailure {
            await sendError(op: .pairClaim, re: header.id, WireError(code: failure.wireCode, message: Self.message(for: failure)))
        } catch {
            await close(goodbye: .protocolViolation)
        }
    }

    /// Long-running: answered when the Mac user decides. Runs beside the frame
    /// loop so heartbeats keep flowing.
    private func pairResult(_ header: EnvelopeHeader) {
        guard device == nil, let pin = BridgeTLS.peerPin(of: connection) else { return }
        waitingForPairResult = true
        timers.append(Task {
            do {
                let result = try await server.pairing.result(for: pin)
                await respond(header, result)
            } catch let failure as PairingFailure {
                await sendError(op: .pairResult, re: header.id, WireError(code: failure.wireCode, message: Self.message(for: failure)))
            } catch {}
            await self.pairResultFinished()
        })
    }

    private func pairResultFinished() { waitingForPairResult = false }

    private static func message(for failure: PairingFailure) -> String {
        switch failure {
        case .noWindow, .codeInvalid, .noClaim: "That pairing code isn't valid."
        case .codeExpired: "That pairing code has expired."
        case .tooManyAttempts: "Too many wrong codes. Start pairing again on the Mac."
        case .rejected: "The Mac didn't allow this device."
        case .timedOut: "Nobody approved the device on the Mac in time."
        }
    }

    // MARK: - Session

    private func hello(_ header: EnvelopeHeader, _ hello: Hello?) async {
        guard device == nil, let hello, let pin = BridgeTLS.peerPin(of: connection) else {
            await close(goodbye: .protocolViolation)
            return
        }
        guard let version = hello.protocolVersions.highestCommon(with: ProtocolVersion.supported) else {
            let details = ["agentMin": "\(ProtocolVersion.supported.lowerBound)", "agentMax": "\(ProtocolVersion.supported.upperBound)",
                           "agentVersion": server.configuration.agentVersion]
            await sendError(op: .sessionHello, re: header.id,
                            WireError(code: .versionUnsupported, message: "No common protocol version.", details: details))
            await close(goodbye: nil)
            return
        }
        guard let record = await server.devices.device(withPin: pin) else {
            await refuseHello(header, .deviceUnknown, "This device isn't paired with this Mac.")
            return
        }
        guard !record.revoked else {
            await refuseHello(header, .deviceRevoked, "This device was removed on the Mac.")
            return
        }
        guard await server.authenticatedSessionCount() < server.configuration.maxSessions else {
            await refuseHello(header, .sessionLimitReached, "Too many devices are connected.")
            return
        }
        device = record
        await releasePreAuthSlot()
        server.eventSink.yield(.deviceConnected(record.id))
        let capabilities = await server.capabilities(for: record)
        let welcome = Welcome(
            protocolVersion: version, agentID: server.configuration.agentID, instanceID: server.instanceID,
            agentName: server.configuration.agentName, agentVersion: server.configuration.agentVersion,
            grants: record.grants, capabilities: capabilities
        )
        await respond(header, welcome)
        try? await framed.raiseLimit()
        startHeartbeats()
    }

    private func refuseHello(_ header: EnvelopeHeader, _ code: ErrorCode, _ message: String) async {
        await sendError(op: .sessionHello, re: header.id, WireError(code: code, message: message))
        await close(goodbye: nil)
    }

    private func startHeartbeats() {
        let interval = server.configuration.heartbeatInterval
        let timeout = server.configuration.heartbeatTimeout
        timers.append(Task { [clock = server.clock] in
            while !Task.isCancelled {
                try? await clock.sleep(for: interval)
                guard !Task.isCancelled else { return }
                if await self.heartbeatTick(timeout: timeout) == false { return }
            }
        })
    }

    /// Sends a heartbeat with the agent's clock (docs 4.11); closes after `timeout` of silence.
    private func heartbeatTick(timeout: TimeInterval) async -> Bool {
        guard !closed else { return false }
        if server.clock.now - lastReceived > timeout {
            await close(goodbye: nil)
            return false
        }
        try? await send(Envelope.heartbeat(agentTime: Date()))
        return true
    }

    private func closeIfStillUnauthenticated() async {
        if device == nil, !waitingForPairResult { await close(goodbye: nil) }
    }

    // MARK: - Sending

    private func respond<B: BridgeBody>(_ request: EnvelopeHeader, _ body: B) async {
        try? await send(Envelope.response(to: request, body))
    }

    private func respondAny(_ request: EnvelopeHeader, _ body: any BridgeBody) async {
        await respond(request, body)
    }

    private func sendError(op: OperationID, re: UUID, _ error: WireError) async {
        try? await send(Envelope<Empty>(kind: .response, op: op, re: re, error: error))
    }

    private func send<B: BridgeBody>(_ envelope: Envelope<B>) async throws {
        guard !closed || envelope.kind == .goodbye else { return }
        guard pendingSends < Self.maxPendingSends else {
            closed = true
            for timer in timers { timer.cancel() }
            for stream in streams.values { stream.cancel() }
            framed.close()
            return
        }
        pendingSends += 1
        defer { pendingSends -= 1 }
        try await framed.send(BridgeJSON.encode(envelope))
    }
}
