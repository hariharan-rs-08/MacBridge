import Foundation
import Network

/// The agent's USB side (ADR-016): finds attached iPhones through usbmuxd,
/// keeps 2 authenticated pipes per device, and splices each pipe into the
/// bridge's loopback listener once the iPhone says `GO`.
public actor USBBridge {
    /// The `usbLinkKey` for a MacBridge device ID (nil: not paired or revoked).
    public typealias KeyLookup = @Sendable (UUID) async -> Data?

    private let keys: KeyLookup
    /// The loopback port of the bridge listener pipes are spliced into.
    private let bridgePort: @Sendable () async -> UInt16?
    private let dial: @Sendable (Int) async -> NWConnection?
    private let queue = DispatchQueue(label: "macbridge.usb")
    private var devices: Set<Int> = []
    private var pipes: [Int: Int] = [:]            // usbmux device -> pipes being kept
    private var failures: [Int: Int] = [:]         // usbmux device -> failed pipes in a row
    private var listenTask: Task<Void, Never>?
    public static let pipesPerDevice = 2
    public static let companionPort: UInt16 = 47810

    /// Seconds before replacing a pipe after `failures` failed in a row: 1, 2,
    /// 4, then 8. While the companion isn't running (or isn't paired) every
    /// dial fails; retrying each second kept about two usbmuxd connections a
    /// second going for as long as an iPhone stayed plugged in.
    public static func retryDelay(failures: Int) -> Int {
        failures <= 0 ? 1 : min(8, 1 << (failures - 1))
    }

    /// - Parameter dial: opens a raw pipe to the iPhone's port (usbmuxd
    ///   `Connect`); tests pass a loopback dialler.
    public init(keys: @escaping KeyLookup, bridgePort: @escaping @Sendable () async -> UInt16?,
                dial: (@Sendable (Int) async -> NWConnection?)? = nil) {
        self.keys = keys
        self.bridgePort = bridgePort
        self.dial = dial ?? { device in await UsbmuxClient.connect(deviceID: device, port: USBBridge.companionPort) }
    }

    /// Follows usbmuxd's attach/detach events (only while this user is at the screen, 4.17).
    public func start() {
        guard listenTask == nil else { return }
        listenTask = Task { [weak self] in
            for await event in UsbmuxClient.events() {
                switch event {
                case let .attached(device): await self?.attached(device)
                case let .detached(device): await self?.detached(device)
                }
            }
        }
    }

    public func stop() {
        listenTask?.cancel()
        listenTask = nil
        devices = []
        pipes = [:]
        failures = [:]
    }

    public var attachedDevices: Set<Int> { devices }

    public func attached(_ device: Int) {
        devices.insert(device)
        topUp(device)
    }

    public func detached(_ device: Int) {
        devices.remove(device)
        pipes[device] = nil
        failures[device] = nil
    }

    private func topUp(_ device: Int) {
        guard devices.contains(device) else { return }
        while pipes[device, default: 0] < Self.pipesPerDevice {
            pipes[device, default: 0] += 1
            Task { await self.runPipe(device) }
        }
    }

    /// One pipe: handshake, wait for GO, splice; then a new one replaces it.
    private func runPipe(_ device: Int) async {
        var spliced = false
        defer {
            pipes[device, default: 1] -= 1
            let failed = spliced ? 0 : failures[device, default: 0] + 1
            if devices.contains(device) { failures[device] = failed }
            let delay = Self.retryDelay(failures: failed)
            Task {
                try? await Task.sleep(for: .seconds(delay))
                await self.topUp(device)
            }
        }
        guard let pipe = await dial(device) else { return }
        guard let helloLine = await Wire.readLine(pipe), let hello = PipeHandshake.parseHello(helloLine),
              let key = await keys(hello.deviceID) else {
            pipe.cancel()
            return
        }
        guard await Wire.write(pipe, PipeHandshake.auth(key: key, nonce: hello.nonce)),
              await Wire.readLine(pipe) == "GO", let port = await bridgePort(),
              let nwPort = NWEndpoint.Port(rawValue: port) else {
            pipe.cancel()
            return
        }
        let bridge = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
        guard await Wire.open(bridge, queue: queue) else {
            pipe.cancel()
            return
        }
        Wire.splice(pipe, bridge)
        spliced = true
    }
}

/// A minimal usbmuxd client over its Unix socket (docs 7.4).
public enum UsbmuxClient {
    public enum Event: Sendable { case attached(Int), detached(Int) }

    static func socket(queue: DispatchQueue) async -> NWConnection? {
        guard FileManager.default.fileExists(atPath: Usbmux.socketPath) else { return nil }
        let connection = NWConnection(to: .unix(path: Usbmux.socketPath), using: .tcp)
        return await Wire.open(connection, queue: queue) ? connection : nil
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
                guard number == 0 else { connection.cancel(); return nil }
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
