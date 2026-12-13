import Foundation
import Security
import X509

/// Self-signed certificates for the agent and device identities (ADR-013).
/// Peers trust each other by SPKI pin, never by certificate chain, so the
/// certificate only has to carry the key and be well-formed.
public enum CertificateFactory {
    public enum Failure: Error, Sendable, CustomStringConvertible {
        case unsupportedKey(String)
        case encoding(String)

        public var description: String {
            switch self {
            case let .unsupportedKey(detail): "unsupported key: \(detail)"
            case let .encoding(detail): "certificate encoding failed: \(detail)"
            }
        }
    }

    /// DER of a self-signed certificate for `signer`, valid from an hour ago for 10 years.
    public static func selfSigned(signer: Certificate.PrivateKey, commonName: String, now: Date = Date()) throws -> Data {
        do {
            let name = try DistinguishedName { CommonName(String(commonName.prefix(64))) }
            let certificate = try Certificate(
                version: .v3,
                serialNumber: Certificate.SerialNumber(),
                publicKey: signer.publicKey,
                notValidBefore: now.addingTimeInterval(-3600),
                notValidAfter: now.addingTimeInterval(3650 * 86_400),
                issuer: name,
                subject: name,
                signatureAlgorithm: .ecdsaWithSHA256,
                extensions: try Certificate.Extensions {
                    Critical(BasicConstraints.notCertificateAuthority)
                    Critical(KeyUsage(digitalSignature: true))
                    try ExtendedKeyUsage([.serverAuth, .clientAuth])
                },
                issuerPrivateKey: signer
            )
            return Data(try certificate.serializeAsPEM().derBytes)
        } catch {
            throw Failure.encoding(String(describing: error))
        }
    }

    /// For a Keychain or Secure Enclave key.
    public static func selfSigned(secKey: SecKey, commonName: String, now: Date = Date()) throws -> Data {
        let signer: Certificate.PrivateKey
        do {
            signer = try Certificate.PrivateKey(secKey)
        } catch {
            throw Failure.unsupportedKey(String(describing: error))
        }
        return try selfSigned(signer: signer, commonName: commonName, now: now)
    }
}
