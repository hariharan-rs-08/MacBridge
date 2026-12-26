import Foundation
import Network

/// The agent's USB side (ADR-016): finds attached iPhones through usbmuxd,
/// keeps 2 authenticated pipes per device, and splices each pipe into the
/// bridge's loopback listener once the iPhone says `GO`.
public actor USBBridge {
    /// The `usbLinkKey` for a MacBridge device ID (nil: not paired or revoked).
    public typealias KeyLookup = @Sendable (UUID) async -> Data?

    /// How one pipe ended.
    enum PipeOutcome: Sendable, Equatable {
        /// Spliced into the bridge listener: the iPhone is using it.
        case spliced
        /// Authenticated, then closed after a while (the companion went to the
        /// background or the session ended): normal, replace it.
        case dropped
        /// Couldn't get a working pipe (nothing listening on the iPhone, not
        /// paired, wrong key, bridge not running): back off.
        case failed
    }

    /// Pairing over the cable (docs 7.4). `identify` says which Mac this is
    /// (nil: the agent can't pair now); `offer` opens a pairing window and
    /// returns its link (nil: refused).
    public struct Pairing: Sendable {
        public var identify: @Sendable () async -> (agentID: UUID, name: String)?
        public var offer: @Sendable () async -> String?

        public init(identify: @escaping @Sendable () async -> (agentID: UUID, name: String)?,
                    offer: @escaping @Sendable () async -> String?) {
            self.identify = identify
            self.offer = offer
        }
    }

    private let keys: KeyLookup
    private let pairing: Pairing?
    /// The loopback port of the bridge listener pipes are spliced into.
    private let bridgePort: @Sendable () async -> UInt16?
    private let dial: @Sendable (Int) async -> NWConnection?
    private let queue = DispatchQueue(label: "macbridge.usb")
    /// One supervisor per attached device; it owns that device's pipes.
    private var supervisors: [Int: Task<Void, Never>] = [:]
    private var listenTask: Task<Void, Never>?
    public static let pipesPerDevice = 2
    public static let companionPort: UInt16 = 47810
    /// An authenticated pipe closed sooner than this counts as a failure
    /// (the iPhone refused the key), later as a normal drop.
    static let shortLived: Duration = .seconds(2)

    /// Seconds before dialling again after `failures` failed pipes in a row:
    /// 1, then 2. While the companion isn't running (the iPhone is locked,
    /// or the app isn't open) every dial fails at once. A refused dial only
    /// goes to usbmuxd on this Mac, so it stays cheap; waiting up to 8 s made
    /// the cable the slowest way back after unlocking.
    public static func retryDelay(failures: Int) -> Int {
        failures <= 1 ? 1 : 2
    }

    /// - Parameter dial: opens a raw pipe to the iPhone's port (usbmuxd
    ///   `Connect`); tests pass a loopback dialler.
    public init(keys: @escaping KeyLookup, bridgePort: @escaping @Sendable () async -> UInt16?,
                pairing: Pairing? = nil, dial: (@Sendable (Int) async -> NWConnection?)? = nil) {
        self.keys = keys
        self.pairing = pairing
        self.bridgePort = bridgePort
        self.dial = dial ?? { device in await UsbmuxClient.connect(deviceID: device, port: USBBridge.companionPort) }
    }

    /// Follows usbmuxd's attach/detach events (only while this user is at the
    /// screen, 4.17). If usbmuxd's connection ends, reconnects with back-off.
    public func start() {
        guard listenTask == nil else { return }
        Log.usb.notice("USB bridge started")
        listenTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                var heard = false
                for await event in UsbmuxClient.events() {
                    heard = true
                    switch event {
                    case let .attached(device): await self?.attached(device)
                    case let .detached(device): await self?.detached(device)
                    }
                }
                guard !Task.isCancelled else { break }
                await self?.detachAll()
                failures = heard ? 1 : failures + 1
                let delay = min(30, 1 << min(failures, 5))
                Log.usb.error("usbmuxd connection ended; reconnecting in \(delay, privacy: .public) s")
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    public func stop() {
        guard listenTask != nil else { return }
        Log.usb.notice("USB bridge stopped (user session inactive)")
        listenTask?.cancel()
        listenTask = nil
        detachAll()
    }

    public var attachedDevices: Set<Int> { Set(supervisors.keys) }

    public func attached(_ device: Int) {
        guard supervisors[device] == nil else { return }
        Log.usb.notice("iPhone attached over USB (usbmuxd device \(device, privacy: .public))")
        supervisors[device] = Task { [weak self] in await self?.supervise(device) }
    }

    public func detached(_ device: Int) {
        guard let supervisor = supervisors.removeValue(forKey: device) else { return }
        Log.usb.notice("iPhone detached (usbmuxd device \(device, privacy: .public))")
        supervisor.cancel()
    }

    private func detachAll() {
        for device in supervisors.keys { detached(device) }
    }

    /// Keeps the device's pipes topped up, one loop per device so retries
    /// can't multiply. While pipes keep failing it probes with a single pipe
    /// and waits 1, then 2 s between dials.
    private func supervise(_ device: Int) async {
        await withTaskGroup(of: PipeOutcome.self) { group in
            var running = 0
            var failures = 0
            while !Task.isCancelled {
                let wanted = failures == 0 ? Self.pipesPerDevice : 1
                while running < wanted {
                    running += 1
                    group.addTask { await self.runPipe(device) }
                }
                guard let outcome = await group.next() else { break }
                running -= 1
                switch outcome {
                case .spliced:
                    failures = 0
                    continue                                   // replace it straight away
                case .dropped:
                    failures = 0
                case .failed:
                    failures += 1
                }
                let delay = Self.retryDelay(failures: failures)
                if failures == 1 || failures == 2 {       // log the change, not every retry
                    Log.usb.info("Device \(device, privacy: .public): USB pipes are failing; retrying every \(delay, privacy: .public) s until the companion answers")
                }
                try? await Task.sleep(for: .seconds(delay))
            }
            group.cancelAll()
        }
    }

    /// One pipe: dial, handshake, wait for GO, splice. Cancelling the task
    /// (detach, stop) closes the pipe.
    private func runPipe(_ device: Int) async -> PipeOutcome {
        guard !Task.isCancelled else { return .failed }
        guard let pipe = await dial(device) else {
            Log.usb.debug("Device \(device, privacy: .public): dial refused (companion not listening on port \(Self.companionPort, privacy: .public))")
            return .failed
        }
        return await withTaskCancellationHandler {
            await handshake(pipe, device: device)
        } onCancel: {
            pipe.cancel()
        }
    }

    private func handshake(_ pipe: NWConnection, device: Int) async -> PipeOutcome {
        guard let helloLine = await Wire.readLine(pipe) else {
            Log.usb.debug("Device \(device, privacy: .public): pipe closed before hello")
            pipe.cancel()
            return .failed
        }
        if PipeHandshake.isPairHello(helloLine) {
            return await offerPairing(pipe, device: device)
        }
        guard let hello = PipeHandshake.parseHello(helloLine) else {
            Log.usb.error("Device \(device, privacy: .public): malformed pipe hello")
            pipe.cancel()
            return .failed
        }
        guard let key = await keys(hello.deviceID) else {
            Log.usb.info("Device \(device, privacy: .public): companion \(hello.deviceID.uuidString, privacy: .public) isn't paired with this Mac (or was revoked)")
            pipe.cancel()
            return .failed
        }
        guard await Wire.write(pipe, PipeHandshake.auth(key: key, nonce: hello.nonce)) else {
            pipe.cancel()
            return .failed
        }
        Log.usb.debug("Device \(device, privacy: .public): pipe authenticated, waiting for GO")
        let waiting = ContinuousClock.now
        guard await Wire.readLine(pipe) == "GO" else {
            pipe.cancel()
            if ContinuousClock.now - waiting < Self.shortLived {
                Log.usb.error("Device \(device, privacy: .public): companion closed the pipe right after AUTH (key mismatch?)")
                return .failed
            }
            Log.usb.debug("Device \(device, privacy: .public): idle pipe closed by the companion")
            return .dropped
        }
        return await splice(pipe, device: device, companion: hello.deviceID.uuidString)
    }

    /// An unpaired companion: say which Mac this is, and on `OFFER?` hand
    /// over a pairing link, then carry its TLS pairing claim like any pipe.
    private func offerPairing(_ pipe: NWConnection, device: Int) async -> PipeOutcome {
        guard let pairing, let mac = await pairing.identify() else {
            Log.usb.info("Device \(device, privacy: .public): unpaired companion, but this Mac can't pair over USB right now")
            pipe.cancel()
            return .failed
        }
        guard await Wire.write(pipe, PipeHandshake.mac(agentID: mac.agentID, name: mac.name)) else {
            pipe.cancel()
            return .failed
        }
        Log.usb.notice("Device \(device, privacy: .public): unpaired companion on the cable; offered pairing with this Mac")
        let waiting = ContinuousClock.now
        guard await Wire.readLine(pipe) == PipeHandshake.offerRequest else {
            pipe.cancel()
            let quick = ContinuousClock.now - waiting < Self.shortLived
            Log.usb.debug("Device \(device, privacy: .public): pairing pipe closed by the companion")
            return quick ? .failed : .dropped
        }
        guard let link = await pairing.offer() else {
            Log.usb.error("Device \(device, privacy: .public): the companion asked to pair, but no pairing window could be opened")
            pipe.cancel()
            return .failed
        }
        guard await Wire.write(pipe, PipeHandshake.offer(link: link)), await Wire.readLine(pipe) == "GO" else {
            Log.usb.error("Device \(device, privacy: .public): the companion didn't take the pairing offer")
            pipe.cancel()
            return .failed
        }
        Log.usb.notice("Device \(device, privacy: .public): pairing offer taken; carrying the pairing claim")
        return await splice(pipe, device: device, companion: "unpaired")
    }

    /// Connects the pipe to the agent's loopback listener.
    private func splice(_ pipe: NWConnection, device: Int, companion: String) async -> PipeOutcome {
        guard let port = await bridgePort(), let nwPort = NWEndpoint.Port(rawValue: port) else {
            Log.usb.error("Device \(device, privacy: .public): GO received but the agent's loopback listener isn't running")
            pipe.cancel()
            return .failed
        }
        let bridge = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
        guard await Wire.open(bridge, queue: queue) else {
            Log.usb.error("Device \(device, privacy: .public): couldn't reach the loopback listener on port \(port, privacy: .public)")
            pipe.cancel()
            return .failed
        }
        Wire.splice(pipe, bridge)
        Log.usb.notice("Device \(device, privacy: .public): pipe spliced into the agent (companion \(companion, privacy: .public))")
        return .spliced
    }
}

/// A minimal usbmuxd client over its Unix socket (docs 7.4).
public enum UsbmuxClient {
    public enum Event: Sendable { case attached(Int), detached(Int) }

    static func socket(queue: DispatchQueue) async -> NWConnection? {
        guard FileManager.default.fileExists(atPath: Usbmux.socketPath) else {
            Log.usb.error("usbmuxd socket \(Usbmux.socketPath, privacy: .public) is missing")
            return nil
        }
        let connection = NWConnection(to: .unix(path: Usbmux.socketPath), using: .tcp)
        guard await Wire.open(connection, queue: queue) else {
            Log.usb.error("Couldn't connect to usbmuxd")
            return nil
        }
        return connection
    }

    /// Attach and detach events for USB devices (Wi-Fi-synced ones ignored).
    public static func events() -> AsyncStream<Event> {
        AsyncStream { continuation in
            let task = Task {
                let queue = DispatchQueue(label: "macbridge.usbmux.listen")
                guard let connection = await socket(queue: queue),
                      let message = try? Usbmux.encode(Usbmux.listen(), tag: 1),
                      await send(connection, message) else {
                    continuation.finish()
                    return
                }
                Log.usb.info("Listening for USB devices through usbmuxd")
                var buffer = Data()
                while !Task.isCancelled, let chunk = await receive(connection) {
                    buffer.append(chunk)
                    while let (_, payload) = try? Usbmux.decode(&buffer) {
                        if let device = Usbmux.usbDevice(in: payload) { continuation.yield(.attached(device)) }
                        if let device = Usbmux.detachedDevice(in: payload) { continuation.yield(.detached(device)) }
                    }
                }
                connection.cancel()
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// `Connect`: after a `Result` of 0 the socket is a raw pipe to the device's port.
    public static func connect(deviceID: Int, port: UInt16) async -> NWConnection? {
        let queue = DispatchQueue(label: "macbridge.usbmux.connect")
        guard let connection = await socket(queue: queue),
              let message = try? Usbmux.encode(Usbmux.connect(deviceID: deviceID, port: port), tag: 2),
              await send(connection, message) else { return nil }
        var buffer = Data()
        while let chunk = await receive(connection, max: 1024) {
            buffer.append(chunk)
            if let (_, payload) = try? Usbmux.decode(&buffer), let number = Usbmux.result(in: payload) {
                guard number == 0 else {
                    // 3 = connection refused: nothing listening on that port on the iPhone.
                    Log.usb.debug("usbmuxd Connect to device \(deviceID, privacy: .public) port \(port, privacy: .public) failed with result \(number, privacy: .public)")
                    connection.cancel()
                    return nil
                }
                return connection
            }
        }
        connection.cancel()
        return nil
    }

    static func send(_ connection: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { continuation.resume(returning: $0 == nil) })
        }
    }

    static func receive(_ connection: NWConnection, max: Int = 65_536) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: max) { data, _, complete, error in
                if let data, !data.isEmpty { continuation.resume(returning: data) } else { continuation.resume(returning: (complete || error != nil) ? nil : Data()) }
            }
        }
    }
}
