import BridgeProtocol
import BridgeTransport
import Foundation
import Network

public struct RequestTimedOut: Error, Sendable {}
public struct ConnectionClosed: Error, Sendable {}

/// Requests and responses over one framed connection: matches each response
/// to its request by `re`, hands everything else (heartbeats, goodbyes,
/// events) to `onInbound`, and reports when the connection ends.
actor FramedRPC {
    let framed: NWFramedConnection
    let registry: OperationRegistry
    private var pending: [UUID: CheckedContinuation<IncomingMessage, Error>] = [:]
    private var reader: Task<Void, Never>?
    private var ended = false
    /// Why the connection ended, for the log (set before `end()`).
    private var endReason = "closed locally"
    private let onInbound: @Sendable (IncomingMessage) async -> Void
    private let onEnded: @Sendable () async -> Void

    init(framed: NWFramedConnection, registry: OperationRegistry = .v1,
         onInbound: @escaping @Sendable (IncomingMessage) async -> Void = { _ in },
         onEnded: @escaping @Sendable () async -> Void = {}) {
        self.framed = framed
        self.registry = registry
        self.onInbound = onInbound
        self.onEnded = onEnded
    }

    func start() {
        reader = Task {
            do {
                for try await frame in framed.frames {
                    guard let message = try? registry.decode(frame) else {   // malformed: drop the connection
                        Log.rpc.error("Dropping the connection: received a malformed frame (\(frame.count, privacy: .public) bytes)")
                        self.setEndReason("malformed frame")
                        break
                    }
                    await route(message)
                }
                self.setEndReason("closed by the peer", ifUnset: true)
            } catch {
                self.setEndReason("receive failed: \(String(describing: error))")
            }
            await end()
        }
    }

    private func route(_ message: IncomingMessage) async {
        if message.header.kind == .response, let re = message.header.re, let waiter = pending.removeValue(forKey: re) {
            waiter.resume(returning: message)
        } else {
            await onInbound(message)
        }
    }

    private func setEndReason(_ reason: String, ifUnset: Bool = false) {
        guard !ended, !ifUnset || endReason == "closed locally" else { return }
        endReason = reason
    }

    private func end() async {
        guard !ended else { return }
        ended = true
        let reason = endReason
        let waiting = pending.count
        Log.rpc.info("Connection ended (\(reason, privacy: .public)); failing \(waiting, privacy: .public) pending request(s)")
        for (_, waiter) in pending { waiter.resume(throwing: ConnectionClosed()) }
        pending = [:]
        framed.close()
        await onEnded()
    }

    /// Sends a request and waits for its response (or `timeout`).
    func request<B: BridgeBody>(_ op: OperationID, _ body: B, id: UUID? = nil, idem: UUID? = nil, deadlineMs: Int? = nil,
                                timeout: TimeInterval) async throws -> IncomingMessage {
        guard !ended else { throw ConnectionClosed() }
        var envelope = Envelope.request(op, body, idem: idem, deadlineMs: deadlineMs)
        if let id { envelope.id = id }
        let id = envelope.id
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            self.timeOut(id)
        }
        defer { timer.cancel() }
        let started = ContinuousClock.now
        do {
            let message = try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                Task {
                    do {
                        try await self.framed.send(BridgeJSON.encode(envelope))
                    } catch {
                        self.fail(id, error)
                    }
                }
            }
            let ms = Self.milliseconds(since: started)
            if let error = message.header.error {
                Log.rpc.error("\(op.rawValue, privacy: .public) refused by the Mac: \(error.code.rawValue, privacy: .public) after \(ms, privacy: .public) ms")
            } else {
                Log.rpc.debug("\(op.rawValue, privacy: .public) ok in \(ms, privacy: .public) ms")
            }
            return message
        } catch {
            let ms = Self.milliseconds(since: started)
            Log.rpc.error("\(op.rawValue, privacy: .public) failed after \(ms, privacy: .public) ms: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }

    func send<B: BridgeBody>(_ envelope: Envelope<B>) async throws {
        guard !ended else { throw ConnectionClosed() }
        try await framed.send(BridgeJSON.encode(envelope))
    }

    func raiseLimit() async throws {
        do {
            try await framed.raiseLimit()
            Log.rpc.debug("Frame limit raised")
        } catch {
            Log.rpc.error("Couldn't raise the frame limit: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    func close() async { await end() }

    private func timeOut(_ id: UUID) {
        pending.removeValue(forKey: id)?.resume(throwing: RequestTimedOut())
    }

    private func fail(_ id: UUID, _ error: Error) {
        pending.removeValue(forKey: id)?.resume(throwing: error)
    }
}

/// Records the pin the agent presented during TLS (set on Network's queue).
final class PinObserver: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Any?
    func set(_ pin: some Sendable) { lock.withLock { value = pin } }
    func get<T>(_: T.Type) -> T? { lock.withLock { value as? T } }
}

/// Opens an `NWConnection` and waits until it is ready or fails.
enum Connector {
    enum Outcome: Sendable { case ready, failed }

    static func open(
        _ connection: NWConnection, queue: DispatchQueue, timeout: TimeInterval,
        onWaiting: (@Sendable (NWError) -> Void)? = nil
    ) async -> Outcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
            let lock = NSLock()
            nonisolated(unsafe) var done = false
            @Sendable func finish(_ outcome: Outcome) {
                let first = lock.withLock { () -> Bool in defer { done = true }; return !done }
                if first {
                    if outcome == .failed { connection.cancel() }
                    continuation.resume(returning: outcome)
                }
            }
            let endpoint = String(describing: connection.endpoint)
            let started = ContinuousClock.now
            // Read and written only on `queue` (state updates and the timer).
            nonisolated(unsafe) var lastWaiting: String?
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let ms = FramedRPC.milliseconds(since: started)
                    Log.connection.info("\(endpoint, privacy: .public): ready (TCP + TLS) in \(ms, privacy: .public) ms")
                    finish(.ready)
                case let .failed(error):
                    Log.connection.error("\(endpoint, privacy: .public): failed: \(String(describing: error), privacy: .public)")
                    finish(.failed)
                case let .waiting(error):
                    let reason = Connector.unsatisfiedReason(connection)
                    lastWaiting = "\(error); path: \(reason)"
                    Log.connection.error("\(endpoint, privacy: .public): waiting: \(String(describing: error), privacy: .public); path: \(reason, privacy: .public)")
                    onWaiting?(error)   // stay open; Allow can still make it ready
                case .preparing:
                    Log.connection.debug("\(endpoint, privacy: .public): preparing")
                default: break
                }
            }
            Log.connection.info("\(endpoint, privacy: .public): opening (timeout \(timeout, privacy: .public) s)")
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                if lock.withLock({ !done }) {
                    Log.connection.error("\(endpoint, privacy: .public): timed out after \(timeout, privacy: .public) s (last waiting reason: \(lastWaiting ?? "none", privacy: .public); state: \(String(describing: connection.state), privacy: .public))")
                }
                finish(.failed)
            }
        }
    }

    /// Why the path is unusable ("local network denied" when the user hasn't
    /// allowed Local Network access), for the log.
    static func unsatisfiedReason(_ connection: NWConnection) -> String {
        guard let path = connection.currentPath else { return "no path yet" }
        guard path.status != .satisfied else { return "satisfied" }
        return "\(path.status), reason \(path.unsatisfiedReason)"
    }
}
