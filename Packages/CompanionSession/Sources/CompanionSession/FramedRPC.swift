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
                    guard let message = try? registry.decode(frame) else { break }   // malformed: drop the connection
                    await route(message)
                }
            } catch {}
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

    private func end() async {
        guard !ended else { return }
        ended = true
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
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do {
                    try await self.framed.send(BridgeJSON.encode(envelope))
                } catch {
                    self.fail(id, error)
                }
            }
        }
    }

    func send<B: BridgeBody>(_ envelope: Envelope<B>) async throws {
        guard !ended else { throw ConnectionClosed() }
        try await framed.send(BridgeJSON.encode(envelope))
    }

    func raiseLimit() async throws { try await framed.raiseLimit() }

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

    static func open(_ connection: NWConnection, queue: DispatchQueue, timeout: TimeInterval) async -> Outcome {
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
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.ready)
                case .failed, .waiting: finish(.failed)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(.failed) }
        }
    }
}
