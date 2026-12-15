import CryptoKit
import Foundation

/// The pipe handshake (docs 7.4): the iPhone says
/// `MacBridge-USB 1 <deviceID> <nonce>`, the Mac answers
/// `AUTH <HMAC-SHA256(usbLinkKey, nonce)>`, the iPhone says `GO` when its
/// TLS client is ready. Lines end with `\n`, at most 200 bytes, and are
/// read byte by byte so no following TLS byte is swallowed.
public enum PipeHandshake {
    public static let maxLine = 200

    public struct Hello: Sendable, Equatable {
        public var deviceID: UUID
        public var nonce: Data
    }

    public static func hello(deviceID: UUID, nonce: Data) -> String {
        "MacBridge-USB 1 \(deviceID.uuidString) \(hex(nonce))\n"
    }

    public static func parseHello(_ line: String) -> Hello? {
        let parts = line.trimmingCharacters(in: .newlines).split(separator: " ")
        guard parts.count == 4, parts[0] == "MacBridge-USB", parts[1] == "1", let id = UUID(uuidString: String(parts[2])),
              let nonce = data(hex: String(parts[3])), nonce.count == 32 else { return nil }
        return Hello(deviceID: id, nonce: nonce)
    }

    public static func auth(key: Data, nonce: Data) -> String {
        "AUTH \(hex(Data(HMAC<SHA256>.authenticationCode(for: nonce, using: SymmetricKey(data: key)))))\n"
    }

    /// Constant-time check of an `AUTH` line.
    public static func verify(_ line: String, key: Data, nonce: Data) -> Bool {
        let parts = line.trimmingCharacters(in: .newlines).split(separator: " ")
        guard parts.count == 2, parts[0] == "AUTH", let mac = data(hex: String(parts[1])) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: nonce, using: SymmetricKey(data: key))
    }

    public static let go = "GO\n"

    // MARK: Pairing over the cable (docs 7.4, USB pairing)
    //
    // An unpaired companion says `MacBridge-USB 1 PAIR`. The Mac answers
    // `MAC <agentID> <base64 name>` (who it is, nothing secret). When the
    // user taps Pair on the iPhone, it says `OFFER?`; the Mac opens a
    // pairing window and answers `OFFER <pairing link>`; the iPhone says `GO`
    // and runs the normal TLS pairing claim through the pipe. The Mac user
    // still approves it after comparing the codes.

    public static let pairHello = "MacBridge-USB 1 PAIR"
    public static let offerRequest = "OFFER?"
    /// An `OFFER` line carries a whole pairing link.
    public static let maxOfferLine = 2048

    public static func isPairHello(_ line: String) -> Bool {
        line.trimmingCharacters(in: .newlines) == pairHello
    }

    public static func mac(agentID: UUID, name: String) -> String {
        "MAC \(agentID.uuidString) \(Data(name.prefix(64).utf8).base64EncodedString())\n"
    }

    public static func offer(link: String) -> String { "OFFER \(link)\n" }

    public static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    public static func data(hex: String) -> Data? {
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
}
