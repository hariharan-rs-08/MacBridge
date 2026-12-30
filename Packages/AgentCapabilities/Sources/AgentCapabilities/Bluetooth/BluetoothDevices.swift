import CoreBluetooth
import Foundation
import IOBluetooth
import IOKit

/// The Mac's paired Bluetooth devices (IOBluetooth, main thread), with
/// connect and disconnect notifications and battery levels.
///
/// Battery: Magic accessories publish `BatteryPercent` in the IORegistry;
/// AirPods and many headphones only through `system_profiler`, read in the
/// background (~1 s) at most every 60 s while an audio device is connected.
@MainActor
public final class BluetoothDevices: NSObject {
    public enum Availability: Sendable, Equatable {
        case ready
        case off
        /// MacBridge isn't allowed to use Bluetooth (Privacy & Security).
        case denied
    }

    public var onChange: (@MainActor () -> Void)?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var profilerLevels: [String: BluetoothBattery] = [:]
    private var profilerReadAt = Date.distantPast
    private var profilerRunning = false
    private var ioLevels: [String: Int] = [:]
    private var ioReadAt = Date.distantPast
    static let batteryAge: TimeInterval = 60

    override public init() { super.init() }

    public var availability: Availability {
        switch CBManager.authorization {
        case .denied, .restricted: return .denied
        default: break
        }
        guard let controller = IOBluetoothHostController.default(),
              controller.powerState == kBluetoothHCIPowerStateON else { return .off }
        return .ready
    }

    /// Listens for connections (once); each connected device then reports its disconnection.
    public func startWatching() {
        guard connectNotification == nil else { return }
        connectNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
        Log.bluetooth.debug("Watching Bluetooth connections")
    }

    public func stopWatching() {
        connectNotification?.unregister()
        connectNotification = nil
        for notification in disconnectNotifications.values { notification.unregister() }
        disconnectNotifications = [:]
    }

    // IOBluetooth may call these on its own thread (connections in
    // particular): they copy what they need and continue on the main thread.
    // Running main-actor code there directly stops the app (Swift 6 check).

    @objc nonisolated private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = BluetoothAddress.normalised(device.addressString ?? ""), name = device.name ?? "?"
        Task { @MainActor in self.connected(address: address, name: name) }
    }

    @objc nonisolated private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = BluetoothAddress.normalised(device.addressString ?? ""), name = device.name ?? "?"
        Task { @MainActor in self.disconnected(address: address, name: name) }
    }

    private func connected(address: String, name: String) {
        if connectNotification != nil, let device = paired(address) { watchDisconnect(device) }
        Log.bluetooth.info("Connected: \(name, privacy: .public)")
        onChange?()
    }

    private func disconnected(address: String, name: String) {
        disconnectNotifications.removeValue(forKey: address)?.unregister()
        Log.bluetooth.info("Disconnected: \(name, privacy: .public)")
        onChange?()
    }

    private func watchDisconnect(_ device: IOBluetoothDevice) {
        let address = BluetoothAddress.normalised(device.addressString ?? "")
        guard !address.isEmpty, disconnectNotifications[address] == nil else { return }
        disconnectNotifications[address] = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:)))
    }

    // MARK: - Reading

    /// Paired devices, connected first, then by name.
    public func devices() -> [BluetoothDeviceInfo] {
        guard availability == .ready else { return [] }
        refreshBatteries()
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        var list: [BluetoothDeviceInfo] = []
        for device in paired {
            guard let raw = device.addressString else { continue }
            let address = BluetoothAddress.normalised(raw)
            let name = device.nameOrAddress ?? raw
            let connected = device.isConnected()
            if connected, connectNotification != nil { watchDisconnect(device) }
            var battery = profilerLevels[address]
            if battery == nil, let level = ioLevels[address] { battery = BluetoothBattery(main: level) }
            list.append(BluetoothDeviceInfo(address: address, name: name,
                                            kind: BluetoothKind(major: device.deviceClassMajor, minor: device.deviceClassMinor, name: name),
                                            connected: connected, battery: battery))
        }
        return list.sorted { ($0.connected ? 0 : 1, $0.name.localizedLowercase) < ($1.connected ? 0 : 1, $1.name.localizedLowercase) }
    }

    private func refreshBatteries() {
        let now = Date()
        if now.timeIntervalSince(ioReadAt) >= Self.batteryAge {
            ioReadAt = now
            ioLevels = Self.registryBatteryLevels()
        }
        let audioConnected = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).contains {
            $0.isConnected() && BluetoothKind(major: $0.deviceClassMajor, minor: $0.deviceClassMinor, name: $0.name ?? "") == .headphones
        }
        guard audioConnected else {
            profilerLevels = [:]
            return
        }
        guard !profilerRunning, now.timeIntervalSince(profilerReadAt) >= Self.batteryAge else { return }
        profilerRunning = true
        profilerReadAt = now
        Task {
            let levels = await Self.profilerBatteryLevels()
            self.profilerRunning = false
            if let levels, levels != self.profilerLevels {
                self.profilerLevels = levels
                self.onChange?()
            }
        }
    }

    /// `system_profiler SPBluetoothDataType -json`; nil when it fails.
    nonisolated static func profilerBatteryLevels() async -> [String: BluetoothBattery]? {
        do throws(ToolRunner.Failure) {
            let output = try await ToolRunner.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], timeout: 10)
            return SystemProfilerBattery.parse(Data(output.text.utf8))
        } catch {
            Log.bluetooth.notice("system_profiler didn't answer: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// `BatteryPercent` of HID accessories (Magic Keyboard, Mouse, Trackpad), by address.
    nonisolated static func registryBatteryLevels() -> [String: Int] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS else {
            return [:]
        }
        defer { IOObjectRelease(iterator) }
        var levels: [String: Int] = [:]
        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            guard let percent = IORegistryEntryCreateCFProperty(service, "BatteryPercent" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? Int,
                  let address = IORegistryEntryCreateCFProperty(service, "DeviceAddress" as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? String,
                  (0...100).contains(percent) else { continue }
            levels[BluetoothAddress.normalised(address)] = percent
        }
        return levels
    }

    // MARK: - Connect and disconnect

    public enum Failure: Error, Sendable, Equatable {
        case unknownDevice
        case failed(Int32)
        case timedOut
    }

    func paired(_ address: String) -> IOBluetoothDevice? {
        let wanted = BluetoothAddress.normalised(address)
        return ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).first {
            BluetoothAddress.normalised($0.addressString ?? "") == wanted
        }
    }

    public func kind(of address: String) -> BluetoothKind? {
        paired(address).map { BluetoothKind(major: $0.deviceClassMajor, minor: $0.deviceClassMinor, name: $0.name ?? "") }
    }

    /// Opens the link (macOS then connects the device's profiles); up to 10 s.
    public func connect(_ address: String) async throws(Failure) {
        guard let device = paired(address) else { throw .unknownDevice }
        if device.isConnected() { return }
        let opener = ConnectionOpener()
        let status = await opener.open(device)
        guard let status else { throw .timedOut }
        guard status == kIOReturnSuccess else { throw .failed(status) }
    }

    public func disconnect(_ address: String) throws(Failure) {
        guard let device = paired(address) else { throw .unknownDevice }
        guard device.isConnected() else { return }
        let status = device.closeConnection()
        guard status == kIOReturnSuccess else { throw .failed(status) }
    }
}

/// `openConnection(_:)` reports back through `connectionComplete(_:status:)`,
/// on whichever thread IOBluetooth chooses; nil after 10 s. The answer is
/// taken once, under a lock.
private final class ConnectionOpener: NSObject, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<IOReturn?, Never>?

    @MainActor
    func open(_ device: IOBluetoothDevice) async -> IOReturn? {
        await withCheckedContinuation { continuation in
            lock.withLock { self.continuation = continuation }
            let started = device.openConnection(self)
            if started != kIOReturnSuccess {
                finish(started)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.finish(nil)
            }
        }
    }

    @objc func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
        finish(status)
    }

    private func finish(_ status: IOReturn?) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: status)
    }
}
