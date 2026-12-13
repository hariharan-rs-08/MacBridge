import Foundation
import Network
import Testing
@testable import BridgeTransport

// Real Network.framework connections on 127.0.0.1 (plain TCP here; in the
// product the framer sits on TLS). These check BridgeFramer against the
// pure FrameCodec, the pre-auth limit and its raise, and odd chunking.

struct TimedOut: Error {}

func withTimeout<T: Sendable>(_ seconds: Double = 5, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask { try await Task.sleep(for: .seconds(seconds)); throw TimedOut() }
        let result = try await group.next()!
        group.cancelAll()
        return result
    }
}

/// A listener whose accepted connections are framed.
final class FramedServer: @unchecked Sendable {
    let listener: NWListener
    let accepted: AsyncStream<NWFramedConnection>
    private let queue = DispatchQueue(label: "test.server")

    init() async throws {
        let parameters = NWParameters.tcp
        BridgeFramer.add(to: parameters)
        listener = try NWListener(using: parameters, on: .any)
        let (stream, continuation) = AsyncStream.makeStream(of: NWFramedConnection.self)
        accepted = stream
        let queue = self.queue
        listener.newConnectionHandler = { connection in
            continuation.yield(NWFramedConnection(connection: connection, queue: queue))
        }
        let listener = self.listener
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { ready.resume() }
                case let .failed(error): if once.claim() { ready.resume(throwing: error) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    var port: NWEndpoint.Port { listener.port! }

    func next() async throws -> NWFramedConnection {
        var iterator = accepted.makeAsyncIterator()
        guard let connection = await iterator.next() else { throw TimedOut() }
        return connection
    }

    deinit { listener.cancel() }
}

final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
}

/// A plain TCP client with no framer: sends raw bytes, decodes replies itself.
final class RawClient: @unchecked Sendable {
    let connection: NWConnection
    private var decoder = FrameDecoder(limit: .postAuth)

    init(port: NWEndpoint.Port) async throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        connection = NWConnection(host: "127.0.0.1", port: port, using: NWParameters(tls: nil, tcp: tcp))
        let connection = self.connection
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { ready.resume() }
                case let .failed(error), let .waiting(error): if once.claim() { ready.resume(throwing: error) }
                default: break
                }
            }
            connection.start(queue: DispatchQueue(label: "test.client"))
        }
    }

    func send(_ bytes: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: bytes, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    /// Reads raw bytes until `count` whole frames have arrived.
    func receiveFrames(_ count: Int) async throws -> [Data] {
        var frames: [Data] = []
        while frames.count < count {
            let chunk: Data = try await withCheckedThrowingContinuation { done in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                    if let error { done.resume(throwing: error) }
                    else if let data { done.resume(returning: data) }
                    else if isComplete { done.resume(throwing: TimedOut()) }
                    else { done.resume(returning: Data()) }
                }
            }
            frames += try decoder.append(chunk)
        }
        return frames
    }

    deinit { connection.cancel() }
}

private func bytes(_ count: Int, seed: UInt8) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &+ Int(seed)) })
}

/// Waits for the server side to fail; returns the error, or nil if it never fails.
private func failure(of server: NWFramedConnection) async -> Error? {
    do {
        for try await _ in server.frames {}
        return nil
    } catch {
        return error
    }
}

@Suite("BridgeFramer over loopback TCP", .serialized)
struct FramerIntegrationTests {
    @Test func oddChunksFromARawClientAreReassembledAndEchoed() async throws {
        try await withTimeout {
            let server = try await FramedServer()
            let client = try await RawClient(port: server.port)
            let originals = [bytes(10, seed: 1), bytes(3000, seed: 2), bytes(1, seed: 3)]
            let stream = try originals.map { try FrameCodec.encode($0) }.reduce(Data(), +)

            let connection = try await server.next()
            let echo = Task {
                var count = 0
                for try await frame in connection.frames {
                    try await connection.send(frame)
                    count += 1
                    if count == originals.count { break }
                }
            }
            var index = 0
            for size in [1, 2, 7, 500, 1, 2000, 9999] where index < stream.count {
                let end = min(index + size, stream.count)
                try await client.send(stream.subdata(in: index..<end))
                index = end
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(try await client.receiveFrames(3) == originals)
            try await echo.value
        }
    }

    @Test func preAuthLimitRefusesALargeFrame() async throws {
        try await withTimeout {
            let server = try await FramedServer()
            let client = try await RawClient(port: server.port)
            let connection = try await server.next()
            try await client.send(FrameCodec.encode(bytes(5000, seed: 4)))
            let error = await failure(of: connection)
            #expect(error as? NWError == BridgeFramer.frameTooLarge, "got \(String(describing: error))")
        }
    }

    @Test func raisedLimitAcceptsTheSameFrame() async throws {
        try await withTimeout {
            let server = try await FramedServer()
            let client = try await RawClient(port: server.port)
            let connection = try await server.next()
            try await connection.raiseLimit()                         // session authenticated
            try await connection.send(Data("ok".utf8))                // tell the client
            #expect(try await client.receiveFrames(1) == [Data("ok".utf8)])

            let large = bytes(5000, seed: 5)
            try await client.send(FrameCodec.encode(large))
            var iterator = connection.frames.makeAsyncIterator()
            #expect(try await iterator.next() == large)
        }
    }

    @Test func zeroLengthFrameIsRefused() async throws {
        try await withTimeout {
            let server = try await FramedServer()
            let client = try await RawClient(port: server.port)
            let connection = try await server.next()
            try await client.send(Data([0, 0, 0, 0]))
            let error = await failure(of: connection)
            #expect(error as? NWError == BridgeFramer.emptyFrame, "got \(String(describing: error))")
        }
    }

    @Test func framedToFramed() async throws {
        try await withTimeout {
            let server = try await FramedServer()
            let parameters = NWParameters.tcp
            BridgeFramer.add(to: parameters)
            let client = NWFramedConnection(connection: NWConnection(host: "127.0.0.1", port: server.port, using: parameters))
            let connection = try await server.next()
            try await connection.raiseLimit()
            try await client.raiseLimit()

            let messages = [bytes(1, seed: 6), bytes(4096, seed: 7), bytes(200_000, seed: 8)]
            for message in messages { try await client.send(message) }
            var received: [Data] = []
            for try await frame in connection.frames {
                received.append(frame)
                try await connection.send(frame)
                if received.count == messages.count { break }
            }
            #expect(received == messages)
            var echoes: [Data] = []
            for try await frame in client.frames {
                echoes.append(frame)
                if echoes.count == messages.count { break }
            }
            #expect(echoes == messages)
            client.close()
        }
    }
}
