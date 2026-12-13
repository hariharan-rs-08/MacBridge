import Foundation

/// The usbmuxd wire format (docs 7.4): a 16-byte little-endian header
/// (total length, version 1 = plist, message type 8 = plist, tag), then an
/// XML property list.
public enum Usbmux {
    public static let socketPath = "/var/run/usbmuxd"
    static let headerSize = 16

    public static func encode(_ payload: [String: Any], tag: UInt32) throws -> Data {
        var dictionary = payload
        dictionary["ClientVersionString"] = "MacBridge"
        dictionary["ProgName"] = "MacBridge"
        let body = try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
        var header = Data()
        for value in [UInt32(headerSize + body.count), 1, 8, tag] { withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) } }
        return header + body
    }

    /// Splits one message off the front of `buffer`, if complete.
    public static func decode(_ buffer: inout Data) throws -> (tag: UInt32, payload: [String: Any])? {
        guard buffer.count >= headerSize else { return nil }
        let length = Int(read(buffer, at: 0))
        guard length >= headerSize, length <= 1 << 20 else { throw UsbmuxError.malformed }
        guard buffer.count >= length else { return nil }
        let tag = read(buffer, at: 12)
        let body = buffer.subdata(in: buffer.startIndex + headerSize..<buffer.startIndex + length)
        buffer.removeFirst(length)
        guard let payload = try PropertyListSerialization.propertyList(from: body, options: [], format: nil) as? [String: Any] else {
            throw UsbmuxError.malformed
        }
        return (tag, payload)
    }

    private static func read(_ data: Data, at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        withUnsafeMutableBytes(of: &value) { $0.copyBytes(from: data[data.startIndex + offset..<data.startIndex + offset + 4]) }
        return UInt32(littleEndian: value)
    }

    public static func listen() -> [String: Any] { ["MessageType": "Listen"] }

    /// `Connect` takes the port in network byte order (docs 7.4).
    public static func connect(deviceID: Int, port: UInt16) -> [String: Any] {
        ["MessageType": "Connect", "DeviceID": deviceID, "PortNumber": Int(port.bigEndian)]
    }

    /// An attached device worth dialling: USB only (Wi-Fi-synced ones are "Network").
    public static func usbDevice(in payload: [String: Any]) -> Int? {
        guard payload["MessageType"] as? String == "Attached",
              let properties = payload["Properties"] as? [String: Any],
              properties["ConnectionType"] as? String == "USB" else { return nil }
        return payload["DeviceID"] as? Int ?? properties["DeviceID"] as? Int
    }

    public static func detachedDevice(in payload: [String: Any]) -> Int? {
        payload["MessageType"] as? String == "Detached" ? payload["DeviceID"] as? Int : nil
    }

    public static func result(in payload: [String: Any]) -> Int? {
        payload["MessageType"] as? String == "Result" ? payload["Number"] as? Int : nil
    }
}

public enum UsbmuxError: Error, Sendable, Equatable {
    case malformed
    case unavailable
    case refused(Int)
}
