import CryptoKit
import Foundation

/// The 6-digit code both screens show during pairing (ADR-013):
///
///     SAS = first 4 bytes of HMAC-SHA256(key: code, "MacBridge-SAS-v1" ‖ agentPin ‖ devicePin)
///           as a big-endian integer, mod 1,000,000, written with 6 digits
///
/// `code` is the one-time code's 16 raw bytes; the pins are the 32-byte
/// SHA-256 digests of each side's SPKI. The order (agent, then device) matters.
public enum ComparisonCode {
    static let label = Data("MacBridge-SAS-v1".utf8)

    public static func compute(code: PairingCode, agent: SPKIPin, device: SPKIPin) -> String {
        let message = label + agent.digest + device.digest
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: code.bytes))
        let value = Data(mac).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let number = Int(value % 1_000_000)
        return String(repeating: "0", count: 6 - String(number).count) + String(number)
    }
}
