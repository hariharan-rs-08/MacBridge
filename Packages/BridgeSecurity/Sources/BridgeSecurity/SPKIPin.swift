import CryptoKit
import Foundation
import Security

/// A key's identity as in ADR-013: SHA-256 of its SubjectPublicKeyInfo (DER),
/// base64url without padding (43 characters). Certificates can be renewed
/// without changing the pin.
public struct SPKIPin: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    /// Accepts only a well-formed pin (43 base64url characters that decode to 32 bytes).
    public init?(rawValue: String) {
        guard rawValue.count == 43, let bytes = Base64URL.decode(rawValue), bytes.count == 32 else { return nil }
        self.rawValue = rawValue
    }

    public init(digest: Data) {
        precondition(digest.count == 32, "SPKI pin needs a SHA-256 digest")
        rawValue = Base64URL.encode(digest)
    }

    /// The 32 digest bytes (used in the comparison code).
    public var digest: Data { Base64URL.decode(rawValue)! }

    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let pin = SPKIPin(rawValue: text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not an SPKI pin"))
        }
        self = pin
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    // MARK: - From keys and certificates

    /// DER prefix of a P-256 SubjectPublicKeyInfo; the 65-byte uncompressed point follows.
    static let p256SPKIPrefix = Data([
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
    ])

    /// From a P-256 public key's uncompressed point (0x04 ‖ X ‖ Y, 65 bytes).
    public init?(p256Point raw: Data) {
        guard raw.count == 65, raw.first == 0x04 else { return nil }
        self.init(digest: Data(SHA256.hash(data: Self.p256SPKIPrefix + raw)))
    }

    public init(publicKey: P256.Signing.PublicKey) {
        self.init(p256Point: publicKey.x963Representation)!
    }

    /// From a Security framework key (Keychain or Secure Enclave). Nil if it isn't P-256.
    public init?(secKey: SecKey) {
        guard let raw = SecKeyCopyExternalRepresentation(secKey, nil) as Data? else { return nil }
        self.init(p256Point: raw)
    }

    /// From the leaf certificate a peer presented in TLS. Nil if its key isn't P-256.
    public init?(certificate: SecCertificate) {
        guard let key = SecCertificateCopyKey(certificate) else { return nil }
        self.init(secKey: key)
    }
}

/// RFC 4648 §5 base64url without padding.
public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ text: String) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base64)
    }
}
