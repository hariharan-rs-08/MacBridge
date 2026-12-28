import Foundation

/// What kind of device a Bluetooth class of device names (Bluetooth
/// Assigned Numbers, "Class of Device"): its symbol, and whether it's an
/// input device (disconnecting it asks first).
public enum BluetoothKind: String, Sendable, Equatable {
    case headphones, speaker, keyboard, pointer, gameController, phone, computer, other

    /// `major`: the 5-bit major class; `minor`: the 6-bit minor class.
    public init(major: UInt32, minor: UInt32, name: String = "") {
        switch major {
        case 0x01: self = .computer
        case 0x02: self = .phone
        case 0x04:      // audio/video
            switch minor {
            case 0x05, 0x07, 0x0A: self = .speaker            // loudspeaker, portable audio, hi-fi
            default: self = .headphones                       // headset, hands-free, headphones…
            }
        case 0x05:      // peripheral: bits 5–4 keyboard / pointing, bits 3–0 the device type
            switch (minor >> 4) & 0x3 {
            case 0x1: self = .keyboard
            case 0x2: self = .pointer
            case 0x3: self = Self.fromName(name) ?? .keyboard  // a combo keyboard and pointer
            default: self = (minor & 0xF) == 0x1 || (minor & 0xF) == 0x2 ? .gameController : (Self.fromName(name) ?? .other)
            }
        default: self = Self.fromName(name) ?? .other
        }
    }

    /// Low-energy devices often have no class: guess from the name.
    static func fromName(_ name: String) -> BluetoothKind? {
        let name = name.lowercased()
        if name.contains("keyboard") { return .keyboard }
        if name.contains("mouse") || name.contains("trackpad") { return .pointer }
        if name.contains("airpods") || name.contains("headphone") || name.contains("buds") || name.contains("beats") { return .headphones }
        if name.contains("speaker") || name.contains("homepod") { return .speaker }
        if name.contains("controller") || name.contains("gamepad") { return .gameController }
        return nil
    }

    public var symbol: String {
        switch self {
        case .headphones: "headphones"
        case .speaker: "hifispeaker"
        case .keyboard: "keyboard"
        case .pointer: "computermouse"
        case .gameController: "gamecontroller"
        case .phone: "iphone"
        case .computer: "laptopcomputer"
        case .other: "dot.radiowaves.left.and.right"
        }
    }

    /// Keyboards, mice and trackpads: the Mac may be left without input.
    public var isInput: Bool { self == .keyboard || self == .pointer }
}

/// One paired device, as the widget shows it.
public struct BluetoothDeviceInfo: Sendable, Equatable {
    /// Lowercase, dash-separated ("a4-83-e7-12-34-56").
    public var address: String
    public var name: String
    public var kind: BluetoothKind
    public var connected: Bool
    public var battery: BluetoothBattery?

    public init(address: String, name: String, kind: BluetoothKind, connected: Bool, battery: BluetoothBattery? = nil) {
        self.address = BluetoothAddress.normalised(address)
        self.name = name
        self.kind = kind
        self.connected = connected
        self.battery = battery
    }

    /// "Connected · 80%", "Connected · L 80% · R 75% · Case 40%", "Not connected".
    public var status: String {
        guard connected else { return String(localized: "Not connected") }
        guard let battery, !battery.text.isEmpty else { return String(localized: "Connected") }
        return String(localized: "Connected") + " · " + battery.text
    }
}

/// Battery levels, in percent: one level, or earbuds' left, right and case.
public struct BluetoothBattery: Sendable, Equatable {
    public var main: Int?
    public var left: Int?
    public var right: Int?
    public var box: Int?

    public init(main: Int? = nil, left: Int? = nil, right: Int? = nil, box: Int? = nil) {
        self.main = main
        self.left = left
        self.right = right
        self.box = box
    }

    public var isEmpty: Bool { main == nil && left == nil && right == nil && box == nil }

    public var text: String {
        if left != nil || right != nil {
            return [left.map { "L \($0)%" }, right.map { "R \($0)%" }, box.map { String(localized: "Case") + " \($0)%" }]
                .compactMap { $0 }.joined(separator: " · ")
        }
        return main.map { "\($0)%" } ?? box.map { String(localized: "Case") + " \($0)%" } ?? ""
    }
}

public enum BluetoothAddress {
    /// "A4:83:E7:12:34:56" or "a4-83-e7-12-34-56" → "a4-83-e7-12-34-56".
    public static func normalised(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces)
    }

    /// Six hex pairs, ":" or "-" separated.
    public static func isValid(_ address: String) -> Bool {
        let parts = normalised(address).split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 6 && parts.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isHexDigit) }
    }
}

/// Battery levels from `system_profiler SPBluetoothDataType -json`
/// (AirPods, Beats and many headphones), by normalised address.
public enum SystemProfilerBattery {
    public static func parse(_ data: Data) -> [String: BluetoothBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [:] }
        var levels: [String: BluetoothBattery] = [:]
        for controller in controllers {
            for key in ["device_connected", "devices_connected"] {
                for entry in controller[key] as? [[String: Any]] ?? [] {
                    for case let fields as [String: Any] in entry.values {
                        guard let address = fields["device_address"] as? String else { continue }
                        let battery = BluetoothBattery(
                            main: percent(fields["device_batteryLevelMain"] ?? fields["device_batteryLevel"]),
                            left: percent(fields["device_batteryLevelLeft"]),
                            right: percent(fields["device_batteryLevelRight"]),
                            box: percent(fields["device_batteryLevelCase"]))
                        if !battery.isEmpty { levels[BluetoothAddress.normalised(address)] = battery }
                    }
                }
            }
        }
        return levels
    }

    /// "80%", "80 %", 80 → 80; anything outside 0…100 → nil.
    static func percent(_ value: Any?) -> Int? {
        let number: Int? = switch value {
        case let text as String: Int(text.filter(\.isNumber))
        case let number as NSNumber: number.intValue
        default: nil
        }
        guard let number, (0...100).contains(number) else { return nil }
        return number
    }
}
