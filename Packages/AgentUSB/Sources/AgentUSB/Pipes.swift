import Foundation
import Network

/// Byte-level helpers over an `NWConnection`.
enum Wire {
    /// Reads one `\n`-terminated line, byte by byte (no read-ahead).
    static func readLine(_ connection: NWConnection, limit: Int = PipeHandshake.maxLine) async -> String? {
        var bytes = Data()
        while bytes.count < limit {
            let byte: Data? = await withCheckedContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { data, _, complete, error in
                    continuation.resume(returning: (error != nil || (data?.isEmpty ?? true) && complete) ? nil : data)
                }
            }
            guard let byte, let value = byte.first else { return nil }
            if value == 0x0A { return String(decoding: bytes, as: UTF8.self) }
            bytes.append(value)
        }
        return nil
    }

    static func write(_ connection: NWConnection, _ text: String) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: Data(text.utf8), completion: .contentProcessed { continuation.resume(returning: $0 == nil) })
        }
    }

    /// Opens a connection and waits until it is ready (or fails).
    static func open(_ connection: NWConnection, queue: DispatchQueue, timeout: TimeInterval = 5) async -> Bool {
        await withCheckedContinuation { continuation in
            let lock = NSLock()
            nonisolated(unsafe) var done = false
            @Sendable func finish(_ ok: Bool) {
                let first = lock.withLock { () -> Bool in defer { done = true }; return !done }
                if first {
                    if !ok { connection.cancel() }
                    continuation.resume(returning: ok)
                }
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }

    /// Copies bytes both ways until either side closes.
    static func splice(_ a: NWConnection, _ b: NWConnection) {
        pump(from: a, to: b)
        pump(from: b, to: a)
    }

    private static func pump(from source: NWConnection, to target: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
            if let data, !data.isEmpty {
                target.send(content: data, completion: .contentProcessed { sendError in
                    if sendError != nil { source.cancel(); target.cancel(); return }
                    if complete || error != nil { target.cancel(); source.cancel() } else { pump(from: source, to: target) }
                })
            } else if complete || error != nil {
                target.cancel()
                source.cancel()
            } else {
                pump(from: source, to: target)
            }
        }
    }
}
