import Foundation
import Security

/// The one-time pairing code (ADR-013): 128 random bits, carried as 22
/// base64url characters in the QR code. Single use, 5 minutes, dropped after
/// 10 wrong attempts (enforced by the agent).
public struct PairingCode: Hashable, Sendable, CustomStringConvertible {
    public let bytes: Data

    public init?(bytes: Data) {
        guard bytes.count == 16 else { return nil }
        self.bytes = bytes
    }

    public init?(text: String) {
        guard text.count == 22, let bytes = Base64URL.decode(text), bytes.count == 16 else { return nil }
        self.bytes = bytes
    }

    /// A fresh code from the system's secure random generator.
    public static func random() -> PairingCode {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "secure random generator failed")
        return PairingCode(bytes: Data(bytes))!
    }

    public var text: String { Base64URL.encode(bytes) }

    /// Never print the code itself (it would end up in logs).
    public var description: String { "PairingCode(redacted)" }

    /// Constant-time comparison, so checking a guess leaks nothing through timing.
    public func matches(_ other: PairingCode) -> Bool {
        zip(bytes, other.bytes).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
