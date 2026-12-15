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

    public static func boot(_ udid: String) async throws(ToolRunner.Failure) {
        _ = try await ToolRunner.run(xcrun, ["simctl", "boot", udid], timeout: 60)
    }

    public static func shutdown(_ udid: String) async throws(ToolRunner.Failure) {
        _ = try await ToolRunner.run(xcrun, ["simctl", "shutdown", udid], timeout: 60)
    }
}
