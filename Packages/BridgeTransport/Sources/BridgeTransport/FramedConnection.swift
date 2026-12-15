import Foundation
import Network

/// One framed, bidirectional message stream (docs 7.5). Application code sees
/// only this; TLS, framing and the transport stay inside BridgeTransport.
public protocol FramedConnection: Sendable {
    func send(_ frame: Data) async throws
    var frames: AsyncThrowingStream<Data, Error> { get }
    /// Call once the session is authenticated: inbound frames may then be up to 1 MiB.
    func raiseLimit() async throws
    func close()
}

/// `FramedConnection` over an `NWConnection` whose parameters include `BridgeFramer`.
public final class NWFramedConnection: FramedConnection, @unchecked Sendable {
    public let connection: NWConnection
    public let frames: AsyncThrowingStream<Data, Error>
    private let continuation: AsyncThrowingStream<Data, Error>.Continuation
    private let queue: DispatchQueue

    /// Starts `connection` (if needed) and begins receiving frames.
    public init(connection: NWConnection, queue: DispatchQueue = DispatchQueue(label: "macbridge.framed")) {
        self.connection = connection
        self.queue = queue
        (frames, continuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: Error.self)
        let continuation = self.continuation
        continuation.onTermination = { @Sendable _ in connection.cancel() }
        let endpoint = String(describing: connection.endpoint)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                Log.transport.info("Connection \(endpoint, privacy: .public) ready (TLS established)")
            case let .waiting(error):
                Log.transport.info("Connection \(endpoint, privacy: .public) waiting: \(String(describing: error), privacy: .public)")
            case .preparing:
                Log.transport.debug("Connection \(endpoint, privacy: .public) preparing")
            case let .failed(error):
                Log.transport.error("Connection \(endpoint, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            case .cancelled:
                Log.transport.debug("Connection \(endpoint, privacy: .public) cancelled")
            default:
                break
            }
            switch state {
            case let .failed(error): continuation.finish(throwing: error)
            case .cancelled: continuation.finish()
            default: break   // `.waiting` can become `.ready` (Local Network permission)
            }
        }
        if connection.state == .setup { connection.start(queue: queue) }
        receiveNext()
    }

    private func receiveNext() {
        connection.receiveMessage { [weak self] content, context, _, error in
            guard let self else { return }
            if let error {
                Log.transport.debug("Receive on \(String(describing: self.connection.endpoint), privacy: .public) ended: \(String(describing: error), privacy: .public)")
                continuation.finish(throwing: error)
                return
            }
            if let content, !content.isEmpty {
                continuation.yield(content)
            }
            if context?.isFinal == true, content == nil {
                continuation.finish()
                return
            }
            receiveNext()
        }
    }

    public func send(_ frame: Data) async throws {
        guard !frame.isEmpty else { throw FrameError.empty }
        guard frame.count <= FrameLimit.postAuth.maxPayload else {
            throw FrameError.tooLarge(length: frame.count, limit: FrameLimit.postAuth.maxPayload)
        }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: frame, contentContext: BridgeFramer.frameContext, isComplete: true,
                            completion: .contentProcessed { error in
                                if let error { done.resume(throwing: error) } else { done.resume() }
                            })
        }
    }

    public func raiseLimit() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: nil, contentContext: BridgeFramer.raiseLimitContext, isComplete: true,
                            completion: .contentProcessed { error in
                                if let error { done.resume(throwing: error) } else { done.resume() }
                            })
        }
    }

    public func close() {
        connection.cancel()
    }
}
