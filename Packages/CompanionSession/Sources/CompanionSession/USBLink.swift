import CryptoKit
import Foundation
import Network

/// The iPhone's end of USB (ADR-016, docs 7.4). The Mac dials
/// `127.0.0.1:47810` through usbmuxd; each pipe is authenticated with the
/// pairing's `usbLinkKey`; the app's own TLS client then reaches the pipe
/// through a single-use loopback splice port. Runs only in the foreground.
public actor USBLink {
    public static let port: UInt16 = 47810
    public static let maxPipes = 2

    public struct Pairing: Sendable {
        public var agentID: UUID
        public var deviceID: UUID
        public var key: Data
        public init(agentID: UUID, deviceID: UUID, key: Data) {
            self.agentID = agentID
            self.deviceID = deviceID
            self.key = key
        }
    }

    private let pairing: @Sendable () -> Pairing?
    private let queue = DispatchQueue(label: "macbridge.usblink")
    private var listener: NWListener?
    private var pipes: [NWConnection] = []
    public nonisolated let changes: AsyncStream<Bool>
    private let changed: AsyncStream<Bool>.Continuation

    public init(pairing: @escaping @Sendable () -> Pairing?) {
        self.pairing = pairing
        (changes, changed) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
    }

    public var hasPipe: Bool { !pipes.isEmpty }

    /// Listens on loopback (call when the app comes to the foreground).
    public func start(port: UInt16 = USBLink.port) async -> UInt16? {
        if let listener { return listener.port?.rawValue }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            Log.usb.error("USB listener couldn't be created on 127.0.0.1:\(port, privacy: .public): \(String(describing: error), privacy: .public)")
            return nil
        }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        return await withCheckedContinuation { continuation in
            let lock = NSLock()
            nonisolated(unsafe) var done = false
            listener.stateUpdateHandler = { state in
                let first: Bool = lock.withLock {
                    switch state {
                    case .ready, .failed, .cancelled: defer { done = true }; return !done
                    default: return false
                    }
                }
                guard first else { return }
                if case .ready = state {
                    Log.usb.notice("USB listener ready on 127.0.0.1:\(listener.port?.rawValue ?? 0, privacy: .public)")
                    continuation.resume(returning: listener.port?.rawValue)
                } else {
                    Log.usb.error("USB listener on 127.0.0.1:\(port, privacy: .public) didn't start: \(String(describing: state), privacy: .public)")
                    continuation.resume(returning: nil)
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Background: no listener, no pipes (docs 7.4 lifecycle).
    public func stop() {
        if listener != nil || !pipes.isEmpty {
            let count = pipes.count
            Log.usb.notice("USB listener stopped; closed \(count, privacy: .public) pipe(s)")
        }
        listener?.cancel()
        listener = nil
        pipes.forEach { $0.cancel() }
        pipes = []
        changed.yield(false)
    }

    private func accept(_ pipe: NWConnection) async {
        let remote = String(describing: pipe.endpoint)
        guard pipes.count < Self.maxPipes, let pairing = pairing() else {
            let reason = pipes.count >= Self.maxPipes ? "already \(Self.maxPipes) pipes" : "not paired"
            Log.usb.info("USB pipe from \(remote, privacy: .public) rejected: \(reason, privacy: .public)")
            pipe.cancel()
            return
        }
        guard await Lines.open(pipe, queue: queue) else {
            Log.usb.error("USB pipe from \(remote, privacy: .public) didn't open")
            return
        }
        var nonce = Data(count: 32)
        _ = nonce.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        let hello = "MacBridge-USB 1 \(pairing.deviceID.uuidString) \(nonce.map { String(format: "%02x", $0) }.joined())\n"
        guard await Lines.write(pipe, hello), let auth = await Lines.readLine(pipe), Self.verify(auth, key: pairing.key, nonce: nonce) else {
            Log.usb.error("USB pipe from \(remote, privacy: .public) rejected: no valid AUTH from the Mac (wrong key, other Mac, or closed)")
            pipe.cancel()
            return
        }
        pipes.append(pipe)
        let count = pipes.count
        Log.usb.notice("USB pipe authenticated (\(count, privacy: .public) ready)")
        changed.yield(true)
    }

    /// Constant-time check of the Mac's `AUTH <hex>` line.
    static func verify(_ line: String, key: Data, nonce: Data) -> Bool {
        let parts = line.split(separator: " ")
        guard parts.count == 2, parts[0] == "AUTH", let mac = Lines.data(hex: String(parts[1])) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: nonce, using: SymmetricKey(data: key))
    }

    /// Takes a pipe and opens a single-use splice port for it. The caller
    /// connects its TLS client to the returned port and then reports the
    /// client's own local port with `admit`.
    public func prepareSplice() async -> Splice? {
        guard !pipes.isEmpty else {
            Log.usb.debug("No USB pipe: using Wi-Fi")
            return nil
        }
        let pipe = pipes.removeFirst()
        if pipes.isEmpty { changed.yield(false) }
        let splice = Splice(pipe: pipe, queue: queue)
        guard await splice.listen() else {
            Log.usb.error("USB splice listener didn't start; dropping the pipe")
            pipe.cancel()
            return nil
        }
        Log.usb.info("USB splice ready on 127.0.0.1:\(splice.port, privacy: .public)")
        return splice
    }

    /// One pipe's splice listener: accepts exactly one connection, and only
    /// from the expected source port (the app's own TLS client).
    public final class Splice: @unchecked Sendable {
        let pipe: NWConnection
        let queue: DispatchQueue
        private let lock = NSLock()
        private var listener: NWListener?
        private var expected: UInt16?
        private var waiting: NWConnection?
        public private(set) var port: UInt16 = 0

        init(pipe: NWConnection, queue: DispatchQueue) {
            self.pipe = pipe
            self.queue = queue
        }

        func listen() async -> Bool {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let listener: NWListener
            do {
                listener = try NWListener(using: parameters)
            } catch {
                Log.usb.error("USB splice listener couldn't be created: \(String(describing: error), privacy: .public)")
                return false
            }
            self.listener = listener
            listener.newConnectionHandler = { [weak self] connection in self?.arrived(connection) }
            let ready: Bool = await withCheckedContinuation { continuation in
                let once = NSLock()
                nonisolated(unsafe) var done = false
                listener.stateUpdateHandler = { state in
                    let first: Bool = once.withLock {
                        switch state {
                        case .ready, .failed, .cancelled: defer { done = true }; return !done
                        default: return false
                        }
                    }
                    guard first else { return }
                    if case .ready = state { continuation.resume(returning: true) } else { continuation.resume(returning: false) }
                }
                listener.start(queue: queue)
            }
            port = listener.port?.rawValue ?? 0
            queue.asyncAfter(deadline: .now() + 10) { [weak self] in self?.close() }     // unused splices don't linger
            return ready && port != 0
        }

        /// The app's TLS client is using `clientPort`.
        public func admit(clientPort: UInt16) {
            let connection: NWConnection? = lock.withLock {
                expected = clientPort
                return waiting
            }
            if let connection { check(connection) }
        }

        private func arrived(_ connection: NWConnection) {
            let ready: Bool = lock.withLock {
                guard waiting == nil else { return false }
                waiting = connection
                return expected != nil
            }
            if ready { check(connection) }
        }

        private func check(_ connection: NWConnection) {
            listener?.cancel()               // single use
            listener = nil
            guard case let .hostPort(_, port)? = connection.endpoint as NWEndpoint?, port.rawValue == lock.withLock({ expected }) else {
                let expected = lock.withLock { self.expected } ?? 0
                Log.usb.error("USB splice rejected \(String(describing: connection.endpoint), privacy: .public): expected client port \(expected, privacy: .public)")
                connection.cancel()
                pipe.cancel()
                return
            }
            connection.start(queue: queue)
            pipe.send(content: Data("GO\n".utf8), completion: .contentProcessed { [pipe] error in
                if let error {
                    Log.usb.error("USB splice: couldn't send GO to the Mac: \(String(describing: error), privacy: .public)")
                    pipe.cancel(); connection.cancel(); return
                }
                Log.usb.info("USB splice connected: TLS client <-> pipe")
                Lines.splice(pipe, connection)
            })
        }

        func close() {
            let unused: Bool = lock.withLock {
                defer { listener = nil }
                listener?.cancel()
                return listener != nil
            }
            if unused { Log.usb.debug("USB splice port \(self.port, privacy: .public) closed unused after 10 s") }
        }
    }
}

/// Line and splice helpers (mirrors AgentUSB's; the two apps share no code here).
enum Lines {
    static func open(_ connection: NWConnection, queue: DispatchQueue) async -> Bool {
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
            queue.asyncAfter(deadline: .now() + 5) { finish(false) }
        }
    }

    static func readLine(_ connection: NWConnection, limit: Int = 200) async -> String? {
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

    static func data(hex: String) -> Data? {
        guard hex.count % 2 == 0, hex.count <= 128 else { return nil }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return Data(bytes)
    }

    static func splice(_ a: NWConnection, _ b: NWConnection) {
        pump(a, b)
        pump(b, a)
    }

    private static func pump(_ source: NWConnection, _ target: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, complete, error in
            if let data, !data.isEmpty {
                target.send(content: data, completion: .contentProcessed { sendError in
                    if sendError != nil || complete || error != nil { source.cancel(); target.cancel(); return }
                    pump(source, target)
                })
            } else if complete || error != nil {
                let why = error.map { String(describing: $0) } ?? "closed"
                Log.usb.debug("USB splice ended: \(why, privacy: .public)")
                source.cancel()
                target.cancel()
            } else {
                pump(source, target)
            }
        }
    }
}
