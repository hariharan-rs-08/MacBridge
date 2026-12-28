import Foundation

public struct SimulatorDevice: Sendable, Equatable {
    public var udid: String
    public var name: String
    public var runtime: String
    public var state: String

    public init(udid: String, name: String, runtime: String, state: String) {
        self.udid = udid
        self.name = name
        self.runtime = runtime
        self.state = state
    }
}

/// `xcrun simctl` (a documented tool, ADR-018 tier 2).
public enum Simulators {
    static let xcrun = "/usr/bin/xcrun"

    public static func list(timeout: TimeInterval = 10) async -> [SimulatorDevice]? {
        let output: ToolRunner.Output
        do {
            output = try await ToolRunner.run(xcrun, ["simctl", "list", "devices", "--json"], timeout: timeout)
        } catch {
            Log.developer.debug("Simulator list unavailable: \(String(describing: error), privacy: .public)")
            return nil
        }
        guard let devices = parse(Data(output.text.utf8)) else {
            Log.developer.error("simctl's device list didn't decode")
            return nil
        }
        return devices
    }

    static func parse(_ data: Data) -> [SimulatorDevice]? {
        struct List: Decodable {
            struct Device: Decodable {
                let udid: String
                let name: String
                let state: String
                let isAvailable: Bool?
            }
            let devices: [String: [Device]]
        }
        guard let list = try? JSONDecoder().decode(List.self, from: data) else { return nil }
        return list.devices.flatMap { runtime, devices in
            devices.filter { $0.isAvailable ?? true }.map {
                SimulatorDevice(udid: $0.udid, name: $0.name, runtime: readable(runtime), state: $0.state)
            }
        }
        .sorted { ($0.state == "Booted" ? 0 : 1, $0.runtime, $0.name) < ($1.state == "Booted" ? 0 : 1, $1.runtime, $1.name) }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-18-0" -> "iOS 18.0".
    static func readable(_ runtime: String) -> String {
        guard let last = runtime.split(separator: ".").last else { return runtime }
        let parts = last.split(separator: "-")
        guard let platform = parts.first else { return runtime }
        return "\(platform) \(parts.dropFirst().joined(separator: "."))"
    }

    /// Boots the device and shows it on the Mac: `simctl boot` alone starts
    /// it without a window. The order matters: Device Hub opens no window for
    /// a device that starts booting after the link.
    public static func boot(_ udid: String) async throws(ToolRunner.Failure) {
        do {
            _ = try await ToolRunner.run(xcrun, ["simctl", "boot", udid], timeout: 60)
        } catch .failed(alreadyBooted) {
            Log.developer.info("Simulator \(udid, privacy: .public) was already booted; showing it")
        }
        await show(udid)
    }

    /// simctl's exit status for "Unable to boot device in current state:
    /// Booted" before Xcode 27, which reports success.
    static let alreadyBooted: Int32 = 149

    /// Opens the device's window. The device runs either way, so a failure
    /// here is logged and doesn't fail the action.
    static func show(_ udid: String) async {
        do {
            let selected = try await ToolRunner.run("/usr/bin/xcode-select", ["-p"], timeout: 5).text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let arguments = openArguments(udid, developerDirectory: URL(fileURLWithPath: selected)) else {
                Log.developer.error("No Device Hub or Simulator app beside \(selected, privacy: .public); the simulator runs without a window")
                return
            }
            _ = try await ToolRunner.run("/usr/bin/open", arguments, timeout: 15)
            Log.developer.info("Showing simulator \(udid, privacy: .public) on the Mac")
        } catch {
            Log.developer.error("Simulator \(udid, privacy: .public) is booted, but its window didn't open: \(String(describing: error), privacy: .public)")
        }
    }

    /// `open`'s arguments for the selected Xcode: the Simulator app (up to
    /// Xcode 26), else Device Hub (Xcode 27) with its link to one device.
    /// Nil when neither is there (Command Line Tools only) or `udid` isn't one.
    static func openArguments(_ udid: String, developerDirectory: URL,
                              exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [String]? {
        guard UUID(uuidString: udid) != nil else { return nil }
        let simulator = developerDirectory.appendingPathComponent("Applications/Simulator.app")
        if exists(simulator) { return ["-a", simulator.path, "--args", "-CurrentDeviceUDID", udid] }
        let deviceHub = developerDirectory.deletingLastPathComponent().appendingPathComponent("Applications/DeviceHub.app")
        if exists(deviceHub) { return ["-a", deviceHub.path, "devices://device/open?id=\(udid)"] }
        return nil
    }

    public static func shutdown(_ udid: String) async throws(ToolRunner.Failure) {
        _ = try await ToolRunner.run(xcrun, ["simctl", "shutdown", udid], timeout: 60)
    }
}
