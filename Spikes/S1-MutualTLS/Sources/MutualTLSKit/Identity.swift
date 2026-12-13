import CryptoKit
import Foundation
import Security
import X509

/// Where the private key lives.
public enum KeyStorage: String, Sendable, CaseIterable {
    case software       // Keychain key, this device only
    case secureEnclave  // Secure Enclave key (iOS device / signed Mac app only)
}

/// Which Keychain holds the items.
/// - `file`: the macOS login (file-based) Keychain. Copied by Migration Assistant.
/// - `dataProtection`: the iOS-style Keychain; supports "this device only" and the
///   Secure Enclave. On macOS it needs a signed app with a keychain access group (S2).
public enum KeychainKind: String, Sendable, CaseIterable {
    case file
    case dataProtection

    public static var platformDefault: KeychainKind {
        #if os(macOS)
        .file
        #else
        .dataProtection
        #endif
    }
}

/// A TLS identity (key + self-signed certificate) and its SPKI pin.
public struct SpikeIdentity: @unchecked Sendable {
    public let identity: SecIdentity
    public let certificate: SecCertificate
    public let spki: String          // base64url(SHA-256(SubjectPublicKeyInfo))
    public let storage: KeyStorage
    public let keychain: KeychainKind
    public let label: String

    /// The private key (for timing signatures in S2).
    public var privateKey: SecKey? {
        var key: SecKey?
        return SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess ? key : nil
    }
}

public enum SpikeError: Error, CustomStringConvertible {
    case keychain(String, OSStatus)
    case keyGeneration(String)
    case certificate(String)
    case spki

    public var description: String {
        switch self {
        case let .keychain(step, status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
            return "Keychain \(step) failed: \(status) (\(message))"
        case let .keyGeneration(detail): return "Key generation failed: \(detail)"
        case let .certificate(detail): return "Certificate failed: \(detail)"
        case .spki: return "Could not read the certificate's public key"
        }
    }
}

public enum IdentityFactory {
    /// Creates a P-256 key in the Keychain, a self-signed certificate for it
    /// (swift-certificates), stores the certificate, and reads both back as a
    /// `SecIdentity`, the form Network.framework needs.
    public static func create(
        label: String, commonName: String, storage: KeyStorage, keychain: KeychainKind = .platformDefault
    ) throws -> SpikeIdentity {
        delete(label: label, keychain: keychain)
        let thisDeviceOnly = keychain == .dataProtection

        var privateAttrs: [String: Any] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrLabel as String: label,
            kSecAttrApplicationTag as String: Data(label.utf8),
        ]
        var attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
        ]
        switch storage {
        case .software:
            if thisDeviceOnly {
                privateAttrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            }
        case .secureEnclave:
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error
            ) else {
                throw SpikeError.keyGeneration("access control: \(String(describing: error?.takeRetainedValue()))")
            }
            privateAttrs[kSecAttrAccessControl as String] = access
            attrs[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
        }
        attrs[kSecPrivateKeyAttrs as String] = privateAttrs
        attrs = scoped(attrs, keychain)

        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(attrs as CFDictionary, &error) else {
            throw SpikeError.keyGeneration(String(describing: error?.takeRetainedValue()))
        }

        let der: [UInt8]
        do {
            let signer = try Certificate.PrivateKey(privateKey)
            let name = try DistinguishedName { CommonName(commonName) }
            let now = Date()
            let certificate = try Certificate(
                version: .v3,
                serialNumber: Certificate.SerialNumber(),
                publicKey: signer.publicKey,
                notValidBefore: now.addingTimeInterval(-3600),
                notValidAfter: now.addingTimeInterval(3650 * 86400),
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
            der = try certificate.serializeAsPEM().derBytes
        } catch {
            throw SpikeError.certificate(String(describing: error))
        }

        guard let secCertificate = SecCertificateCreateWithData(nil, Data(der) as CFData) else {
            throw SpikeError.certificate("SecCertificateCreateWithData returned nil")
        }
        var certificateAttrs: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: secCertificate,
            kSecAttrLabel as String: label,
        ]
        if thisDeviceOnly {
            certificateAttrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        let addStatus = SecItemAdd(scoped(certificateAttrs, keychain) as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw SpikeError.keychain("add certificate", addStatus) }

        let identity = try findIdentity(for: secCertificate, label: label, keychain: keychain)

        return SpikeIdentity(
            identity: identity,
            certificate: secCertificate,
            spki: try SPKI.pin(of: secCertificate),
            storage: storage,
            keychain: keychain,
            label: label
        )
    }

    /// Pairs our certificate with its private key. A label query is not enough:
    /// on the macOS file-based Keychain the label filter is ignored for
    /// identities, and the query returns some other identity (found in this
    /// spike: an unrelated RSA signing identity).
    static func findIdentity(for certificate: SecCertificate, label: String, keychain: KeychainKind) throws -> SecIdentity {
        let expected = SecCertificateCopyData(certificate) as Data
        #if os(macOS)
        if keychain == .file {
            var identity: SecIdentity?
            let status = SecIdentityCreateWithCertificate(nil, certificate, &identity)
            guard status == errSecSuccess, let identity else { throw SpikeError.keychain("create identity", status) }
            try check(identity, matches: expected)
            return identity
        }
        #endif
        var result: CFTypeRef?
        let status = SecItemCopyMatching(scoped([
            kSecClass as String: kSecClassIdentity,
            kSecAttrLabel as String: label,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnRef as String: true,
        ], keychain) as CFDictionary, &result)
        guard status == errSecSuccess, let all = result as? [SecIdentity] else {
            throw SpikeError.keychain("find identity", status)
        }
        for identity in all where (try? check(identity, matches: expected)) != nil { return identity }
        throw SpikeError.keychain("find identity (no match for our certificate)", errSecItemNotFound)
    }

    /// Adds kSecUseDataProtectionKeychain for the data-protection Keychain.
    static func scoped(_ query: [String: Any], _ keychain: KeychainKind) -> [String: Any] {
        guard keychain == .dataProtection else { return query }
        var query = query
        query[kSecUseDataProtectionKeychain as String] = true
        return query
    }

    static func check(_ identity: SecIdentity, matches expected: Data) throws {
        var certificate: SecCertificate?
        let status = SecIdentityCopyCertificate(identity, &certificate)
        guard status == errSecSuccess, let certificate,
              SecCertificateCopyData(certificate) as Data == expected
        else { throw SpikeError.keychain("identity does not match our certificate", status) }
    }

    /// Removes the key and certificate stored under `label`.
    public static func delete(label: String, keychain: KeychainKind = .platformDefault) {
        // Certificates are found through the key's public-key hash: in the file
        // Keychain a certificate's label doesn't stick, so deleting by label
        // left certificates behind (found while building BridgeSecurity).
        var result: CFTypeRef?
        let keyQuery = scoped([
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Data(label.utf8),
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ], keychain)
        if SecItemCopyMatching(keyQuery as CFDictionary, &result) == errSecSuccess, let keys = result as? [[String: Any]] {
            for hash in keys.compactMap({ $0[kSecAttrApplicationLabel as String] as? Data }) {
                SecItemDelete(scoped([kSecClass as String: kSecClassCertificate, kSecAttrPublicKeyHash as String: hash], keychain) as CFDictionary)
            }
        }
        SecItemDelete(scoped([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: Data(label.utf8)], keychain) as CFDictionary)
        for itemClass in [kSecClassCertificate, kSecClassKey] {
            SecItemDelete(scoped([kSecClass as String: itemClass, kSecAttrLabel as String: label], keychain) as CFDictionary)
        }
    }
}

/// SPKI pin as in ADR-013: base64url(SHA-256(SubjectPublicKeyInfo DER)).
public enum SPKI {
    /// DER prefix of a P-256 SubjectPublicKeyInfo, followed by the 65-byte uncompressed point.
    static let p256Prefix: [UInt8] = [
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
    ]

    public static func pin(of certificate: SecCertificate) throws -> String {
        guard let key = SecCertificateCopyKey(certificate),
              let raw = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              raw.count == 65, raw.first == 0x04
        else { throw SpikeError.spki }
        let digest = SHA256.hash(data: Data(p256Prefix) + raw)
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// DER of the certificate, for cross-checking the pin with openssl.
    public static func der(of certificate: SecCertificate) -> Data {
        SecCertificateCopyData(certificate) as Data
    }
}
