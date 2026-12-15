import BridgeSecurity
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

    /// A Mac on the cable that offered to pair (this iPhone isn't paired).
    public struct MacOnCable: Sendable, Equatable {
        public var agentID: UUID
        public var name: String
        public init(agentID: UUID, name: String) {
            self.agentID = agentID
            self.name = name
        }
    }

    private let pairing: @Sendable () -> Pairing?
    private let queue = DispatchQueue(label: "macbridge.usblink")
    private var listener: NWListener?
    private var pipes: [NWConnection] = []
    /// Unpaired: pipes from a Mac that offered to pair, waiting for the user.
    private var pairingPipes: [(pipe: NWConnection, mac: MacOnCable)] = []
    public nonisolated let changes: AsyncStream<Bool>
    private let changed: AsyncStream<Bool>.Continuation
    /// The Mac on the cable that can pair now, or nil.
    public nonisolated let macsOnCable: AsyncStream<MacOnCable?>
    private let macOnCableChanged: AsyncStream<MacOnCable?>.Continuation

    public init(pairing: @escaping @Sendable () -> Pairing?) {
        self.pairing = pairing
        (changes, changed) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        (macsOnCable, macOnCableChanged) = AsyncStream.makeStream(of: MacOnCable?.self, bufferingPolicy: .bufferingNewest(1))
    }

    public var hasPipe: Bool { !pipes.isEmpty }
    /// Pipes from a Mac offering to pair, waiting for the user's tap.
    public var pairingOfferCount: Int { pairingPipes.count }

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
        clearPairingOffers()
    }

    private func accept(_ pipe: NWConnection) async {
        let remote = String(describing: pipe.endpoint)
        guard let pairing = pairing() else {
            await acceptForPairing(pipe)
            return
        }
        guard pipes.count < Self.maxPipes else {
            Log.usb.info("USB pipe from \(remote, privacy: .public) rejected: already \(Self.maxPipes, privacy: .public) pipes")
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

    // MARK: Pairing over the cable (docs 7.4, USB pairing)

    /// Unpaired: ask the Mac who it is and keep the pipe for the user's tap.
    private func acceptForPairing(_ pipe: NWConnection) async {
        guard pairingPipes.count < Self.maxPipes else {
            Log.usb.debug("USB pairing pipe rejected: already \(Self.maxPipes, privacy: .public) waiting")
            pipe.cancel()
            return
        }
        guard await Lines.open(pipe, queue: queue),
              await Lines.write(pipe, "MacBridge-USB 1 PAIR\n"),
              let line = await Lines.readLine(pipe, timeout: 5, queue: queue),
              let mac = Self.parseMac(line) else {
            Log.usb.info("USB pipe from an unpaired companion: the Mac didn't identify itself (pairing over USB not offered)")
            pipe.cancel()
            return
        }
        guard pairing() == nil else {            // paired meanwhile
            pipe.cancel()
            return
        }
        pairingPipes.append((pipe, mac))
        Log.usb.notice("Mac \(mac.agentID.uuidString, privacy: .public) on the cable offers pairing")
        macOnCableChanged.yield(mac)
    }

    /// `MAC <agentID> <base64 name>`.
    static func parseMac(_ line: String) -> MacOnCable? {
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[0] == "MAC", let id = UUID(uuidString: String(parts[1])),
              let nameData = Data(base64Encoded: String(parts[2])), nameData.count <= 256 else { return nil }
        let name = String(decoding: nameData, as: UTF8.self)
            .unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
            .map(String.init).joined()
        return MacOnCable(agentID: id, name: name.isEmpty ? "Mac" : String(name.prefix(64)))
    }

    /// The user tapped Pair over USB: ask the Mac for a pairing link and get a
    /// splice for the pairing's TLS client. Nil when the cable is gone or the
    /// Mac refused.
    public func requestPairing() async -> (PairingPayload, Splice)? {
        while !pairingPipes.isEmpty {
            let (pipe, mac) = pairingPipes.removeFirst()
            macOnCableChanged.yield(pairingPipes.first?.mac)
            guard await Lines.write(pipe, "OFFER?\n"),
                  let line = await Lines.readLine(pipe, limit: 2048, timeout: 10, queue: queue),
                  line.hasPrefix("OFFER ") else {
                Log.usb.error("USB pairing: no offer from the Mac on this pipe; trying the next")
                pipe.cancel()
                continue
            }
            let payload: PairingPayload
            do {
                payload = try PairingPayload.parseUSBOffer(String(line.dropFirst("OFFER ".count)))
            } catch {
                pipe.cancel()
                continue
            }
            guard payload.agentID == mac.agentID else {
                Log.usb.error("USB pairing: the offer names a different Mac than the pipe; refused")
                pipe.cancel()
                continue
            }
            let splice = Splice(pipe: pipe, queue: queue)
            guard await splice.listen() else {
                Log.usb.error("USB pairing: the splice listener didn't start")
                pipe.cancel()
                return nil
            }
            Log.usb.notice("USB pairing: offer received; splice ready on port \(splice.port, privacy: .public)")
            return (payload, splice)
        }
        Log.usb.error("USB pairing: no pipe from a Mac is waiting (cable unplugged or the Mac stopped)")
        return nil
    }

    /// Paired, unplugged or in the background: drop the pairing pipes.
    public func clearPairingOffers() {
        guard !pairingPipes.isEmpty else { return }
        pairingPipes.forEach { $0.pipe.cancel() }
        pairingPipes = []
        macOnCableChanged.yield(nil)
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

        /// Opens a TLS client through this splice: connects to the splice
        /// port and admits the client's own local port.
        func connect(using parameters: NWParameters, queue: DispatchQueue,
                            timeout: TimeInterval) async -> (NWConnection, Connector.Outcome) {
            let connection = NWConnection(to: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any),
                                          using: parameters)
            let opening = Task { await Connector.open(connection, queue: queue, timeout: timeout) }
            for _ in 0..<300 {
                if case let .hostPort(_, local)? = connection.currentPath?.localEndpoint {
                    admit(clientPort: local.rawValue)
                    break
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            if connection.currentPath?.localEndpoint == nil {
                Log.usb.error("Splice: the TLS client's local port never appeared; it can't be admitted")
            }
            return (connection, await opening.value)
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

    /// `readLine` that gives up (and closes the connection) after `timeout`.
    static func readLine(_ connection: NWConnection, limit: Int = 200, timeout: TimeInterval,
                         queue: DispatchQueue) async -> String? {
        let finished = Finished()
        queue.asyncAfter(deadline: .now() + timeout) {
            if !finished.isSet {
                Log.usb.debug("Line read timed out after \(timeout, privacy: .public) s; closing the pipe")
                connection.cancel()
            }
        }
        let line = await readLine(connection, limit: limit)
        finished.set()
        return line
    }

    final class Finished: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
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
