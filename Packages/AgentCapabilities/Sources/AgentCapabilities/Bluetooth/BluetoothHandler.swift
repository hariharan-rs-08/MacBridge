import AgentRuntime
import BridgeProtocol
import Foundation

/// Bluetooth (2026-12-29): the `bluetooth` topic and connect / disconnect.
///
/// - `bluetooth.on`: Bluetooth is on and MacBridge may use it.
/// - `bluetooth.status`: "ready", "off" or "denied".
/// - `bluetooth.message`: why the list is empty ("Bluetooth is off").
/// - `bluetooth.devices`: paired devices, connected first. Rows: `id`
///   (address), `label`, `symbol`, `status`, `connected`, `notConnected`,
///   `input` and `output` (connected and not input / input).
/// - `bluetooth.connected`: connected devices only (the small card).
///
/// Disconnecting a keyboard, mouse or trackpad is its own operation, which
/// asks first: the Mac may be left without input.
public actor BluetoothHandler: OperationHandler, StateProvider {
    public struct Sources: Sendable {
        public var availability: @Sendable () async -> BluetoothDevices.Availability
        public var devices: @Sendable () async -> [BluetoothDeviceInfo]
        public var kind: @Sendable (String) async -> BluetoothKind?
        public var connect: @Sendable (String) async throws(BluetoothDevices.Failure) -> Void
        public var disconnect: @Sendable (String) async throws(BluetoothDevices.Failure) -> Void
        public var watch: @Sendable (Bool) async -> Void

        public init(availability: @escaping @Sendable () async -> BluetoothDevices.Availability,
                    devices: @escaping @Sendable () async -> [BluetoothDeviceInfo],
                    kind: @escaping @Sendable (String) async -> BluetoothKind?,
                    connect: @escaping @Sendable (String) async throws(BluetoothDevices.Failure) -> Void,
                    disconnect: @escaping @Sendable (String) async throws(BluetoothDevices.Failure) -> Void,
                    watch: @escaping @Sendable (Bool) async -> Void) {
            self.availability = availability
            self.devices = devices
            self.kind = kind
            self.connect = connect
            self.disconnect = disconnect
            self.watch = watch
        }

        @MainActor
        public static func system(_ reader: BluetoothDevices) -> Sources {
            Sources(
                availability: { await MainActor.run { reader.availability } },
                devices: { await MainActor.run { reader.devices() } },
                kind: { address in await MainActor.run { reader.kind(of: address) } },
                connect: { address throws(BluetoothDevices.Failure) in try await reader.connect(address) },
                disconnect: { address throws(BluetoothDevices.Failure) in
                    let result: Result<Void, BluetoothDevices.Failure> = await MainActor.run {
                        do throws(BluetoothDevices.Failure) { try reader.disconnect(address); return .success(()) } catch { return .failure(error) }
                    }
                    try result.get()
                },
                watch: { on in await MainActor.run { on ? reader.startWatching() : reader.stopWatching() } })
        }
    }

    public nonisolated let changes: AsyncStream<Void>
    private let changed: AsyncStream<Void>.Continuation
    private let sources: Sources
    private var watchedAt = Date.distantPast
    private var watching = false
    private var stopper: Task<Void, Never>?
    static let watchWindow: TimeInterval = 25

    public init(sources: Sources) {
        self.sources = sources
        (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    /// A device connected or disconnected, or a battery level arrived.
    public nonisolated func deviceChanged() { changed.yield() }

    public nonisolated var topics: [String: Set<PermissionID>] { ["bluetooth": [.metricsRead]] }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.bluetoothConnect, kind: .command, permission: .mediaControl, rateLimit: RateLimit(10, per: 10)),
            OperationPolicy(.bluetoothDisconnect, kind: .command, permission: .mediaControl, rateLimit: RateLimit(10, per: 10)),
            OperationPolicy(.bluetoothDisconnectInput, kind: .command, permission: .mediaControl, allowedWhileLocked: false,
                            requiresConfirmation: true, rateLimit: RateLimit(5, per: 10)),
        ]
    }

    public func availability(of op: OperationID) async -> Availability {
        await sources.availability() == .ready ? .available : .disabled
    }

    // MARK: - State

    public func values(for topic: String) async -> [String: StateItem] {
        guard topic == "bluetooth" else { return [:] }
        await watch()
        let availability = await sources.availability()
        let devices = availability == .ready ? await sources.devices() : []
        let rows = devices.map(Self.row)
        // The small card: connected devices, lowest battery first (X12).
        let connected = devices.filter(\.connected)
            .sorted { ($0.battery?.lowest ?? 101, $0.name) < ($1.battery?.lowest ?? 101, $1.name) }
        let single = connected.count == 1 ? connected.first : nil
        let level = single?.battery?.lowest
        return [
            "bluetooth.on": .bool(availability == .ready),
            "bluetooth.status": .text(Self.status(availability)),
            "bluetooth.message": .text(Self.message(availability, deviceCount: devices.count)),
            "bluetooth.devices": .rows(rows),
            "bluetooth.connected": .rows(connected.map(Self.row)),
            "bluetooth.none": .bool(devices.isEmpty),
            "bluetooth.any": .bool(!devices.isEmpty),
            "bluetooth.nothingConnected": .bool(!devices.isEmpty && connected.isEmpty),
            "bluetooth.many": .bool(connected.count >= 2),
            "bluetooth.single": .bool(single != nil),
            "bluetooth.singleHasBattery": .bool(level != nil),
            "bluetooth.singleNoBattery": .bool(single != nil && level == nil),
            "bluetooth.singleName": .text(single?.name ?? ""),
            "bluetooth.singleSymbol": .text(single?.symbol ?? ""),
            "bluetooth.singleBattery": .number(Double(level ?? 0)),
            "bluetooth.singleLevel": .text((level ?? 100) <= BluetoothBattery.lowLevel ? "critical" : "normal"),
            "bluetooth.moreText": .text(connected.count > 2 ? String(localized: "\(connected.count - 2) more connected") : ""),
            "bluetooth.pairedText": .text(String(localized: "\(devices.count) paired devices")),
        ]
    }

    /// "ready", "off" or "denied": which part of the card shows.
    static func status(_ availability: BluetoothDevices.Availability) -> String {
        switch availability {
        case .ready: "ready"
        case .off: "off"
        case .denied: "denied"
        }
    }

    static func message(_ availability: BluetoothDevices.Availability, deviceCount: Int) -> String {
        switch availability {
        case .off: String(localized: "Bluetooth is off on the Mac.")
        case .denied: String(localized: "Allow Bluetooth for MacBridge in System Settings › Privacy & Security on the Mac.")
        case .ready: deviceCount == 0 ? String(localized: "No paired devices.") : ""
        }
    }

    static func row(_ device: BluetoothDeviceInfo) -> [String: ParamValue] {
        let battery = device.connected ? device.battery : nil
        let low = battery?.isLow ?? false
        let state = device.connected ? String(localized: "connected") : String(localized: "not connected")
        let spoken = [device.name, state, battery?.spoken ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        return [
            "id": .string(device.address),
            "label": .string(device.name),
            "symbol": .string(device.symbol),
            "status": .string(device.status),
            "connected": .bool(device.connected),
            "notConnected": .bool(!device.connected),
            "input": .bool(device.connected && device.kind.isInput),
            "output": .bool(device.connected && !device.kind.isInput),
            // Level 8 (X12): the name's colour, the battery with its symbol
            // and a red "Low", the full list's groups, VoiceOver's sentence.
            "nameTone": .string(device.connected ? "label" : "secondary"),
            "battery": .string(battery?.text ?? ""),
            "batterySymbol": .string(battery?.symbol ?? ""),
            "batteryLow": .string(low ? String(localized: "Low") : ""),
            "batteryTone": .string(low ? "critical" : ""),
            "group": .string(device.connected ? String(localized: "Connected") : String(localized: "Not connected")),
            "spoken": .string(spoken),
        ]
    }

    /// Notifications run while a device has asked in the last 25 s.
    private func watch() async {
        watchedAt = Date()
        if !watching {
            watching = true
            await sources.watch(true)
        }
        guard stopper == nil else { return }
        stopper = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.watchWindow))
                guard let self, await self.stopIfIdle() else { break }
            }
        }
    }

    /// True while still watched.
    private func stopIfIdle() async -> Bool {
        guard Date().timeIntervalSince(watchedAt) >= Self.watchWindow else { return true }
        watching = false
        stopper = nil
        await sources.watch(false)
        Log.bluetooth.debug("No device watching Bluetooth: notifications stop")
        return false
    }

    // MARK: - Connect and disconnect

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        guard let op = request.header.op, let body = request.body(as: BluetoothDeviceRef.self),
              BluetoothAddress.isValid(body.address) else {
            throw WireError(code: .invalidInput, message: "Unknown device.")
        }
        guard let kind = await sources.kind(body.address) else {
            throw WireError(code: .invalidInput, message: "That device isn’t paired with this Mac.")
        }
        // Input devices only through the operation that asks first, others never through it.
        if op == .bluetoothDisconnect, kind.isInput {
            Log.bluetooth.info("Disconnect refused: \(kind.rawValue, privacy: .public) needs bluetooth.disconnectInput")
            throw WireError(code: .invalidInput, message: "Disconnecting a keyboard, mouse or trackpad must be confirmed.")
        }
        if op == .bluetoothDisconnectInput, !kind.isInput {
            throw WireError(code: .invalidInput, message: "That device isn’t a keyboard, mouse or trackpad.")
        }
        let started = Date()
        do throws(BluetoothDevices.Failure) {
            if op == .bluetoothConnect { try await sources.connect(body.address) } else { try await sources.disconnect(body.address) }
        } catch {
            Log.bluetooth.error("\(op.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            throw switch error {
            case .unknownDevice: WireError(code: .invalidInput, message: "That device isn’t paired with this Mac.")
            case .timedOut: WireError(code: .failed, message: "The device didn’t answer. Make sure it’s on and nearby.")
            case .failed: WireError(code: .failed, message: op == .bluetoothConnect
                                    ? "Couldn’t connect. Make sure the device is on and nearby."
                                    : "Couldn’t disconnect the device.")
            }
        }
        Log.bluetooth.info("\(op.rawValue, privacy: .public) (\(kind.rawValue, privacy: .public)) ok in \(Date().timeIntervalSince(started), format: .fixed(precision: 2), privacy: .public) s")
        changed.yield()
        return Empty()
    }
}
