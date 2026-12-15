import Foundation
import Security

/// Where a private key lives. The agent and the companion prefer the Secure
/// Enclave and fall back to a software key (this device only) where there is
/// none (docs 6.10; spikes S1 and S2).
public enum KeyStorage: String, Sendable, Equatable {
    case secureEnclave, software
}

/// Which Keychain the store uses.
/// - `dataProtection`: the product's choice: "this device only", Secure Enclave
///   capable. On macOS it needs a signed app with a keychain access group.
/// - `file`: the macOS login Keychain. Only for tests run by `swift test`, which
///   is unsigned and can't use the data-protection Keychain.
public enum KeychainKind: String, Sendable, Equatable {
    case dataProtection, file
}

/// A TLS identity (key + self-signed certificate) and its pin.
public struct DeviceIdentity: @unchecked Sendable {
    public let identity: SecIdentity
    public let certificate: SecCertificate
    public let pin: SPKIPin
    public let storage: KeyStorage
    public let label: String

    public init(identity: SecIdentity, certificate: SecCertificate, pin: SPKIPin, storage: KeyStorage, label: String) {
        self.identity = identity
        self.certificate = certificate
        self.pin = pin
        self.storage = storage
        self.label = label
    }
}

public enum IdentityStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    case keychain(step: String, status: OSStatus)
    case keyGeneration(String)
    case certificate(String)

    public var description: String {
        switch self {
        case let .keychain(step, status):
            "Keychain \(step) failed: \(status) (\(SecCopyErrorMessageString(status, nil) as String? ?? "unknown"))"
        case let .keyGeneration(detail): "key generation failed: \(detail)"
        case let .certificate(detail): "certificate failed: \(detail)"
        }
    }
}

/// Creates, loads and deletes the long-lived identity (agent or device).
public protocol IdentityStore: Sendable {
    func load(label: String) throws -> DeviceIdentity?
    /// Creates a new identity, replacing any under the same label. Uses the
    /// Secure Enclave when `preferSecureEnclave` and available, otherwise a software key.
    func create(label: String, commonName: String, preferSecureEnclave: Bool) throws -> DeviceIdentity
    func delete(label: String)
}

/// The Keychain-backed store. Identities are always matched by certificate
/// bytes, never by a label query alone (spike S1 found the file Keychain
/// returning an unrelated identity for a label query).
public struct KeychainIdentityStore: IdentityStore {
    public let keychain: KeychainKind
    public let accessGroup: String?

    public init(keychain: KeychainKind = .dataProtection, accessGroup: String? = nil) {
        self.keychain = keychain
        self.accessGroup = accessGroup
    }

    public func load(label: String) throws -> DeviceIdentity? {
        do {
            let identity = try loadIdentity(label: label)
            if let identity {
                Log.identity.info("Loaded identity \(label, privacy: .public) (key in \(identity.storage.rawValue, privacy: .public))")
            } else {
                Log.identity.info("No identity stored under \(label, privacy: .public)")
            }
            return identity
        } catch {
            Log.identity.error("Loading identity \(label, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    private func loadIdentity(label: String) throws -> DeviceIdentity? {
        guard let key = try privateKey(label: label) else { return nil }
        // The certificate is found through the key's public-key hash, not its
        // label: label queries proved unreliable in the file Keychain.
        var result: CFTypeRef?
        let status = SecItemCopyMatching(scoped([
            kSecClass as String: kSecClassCertificate,
            kSecAttrPublicKeyHash as String: key.publicKeyHash,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]) as CFDictionary, &result)
        if status == errSecItemNotFound {   // key without certificate: treat as absent
            Log.identity.error("Key \(label, privacy: .public) has no certificate; treating the identity as absent")
            return nil
        }
        guard status == errSecSuccess, let found = result, CFGetTypeID(found) == SecCertificateGetTypeID() else {
            throw IdentityStoreError.keychain(step: "find certificate", status: status)
        }
        let certificate = found as! SecCertificate   // type checked above
        let identity = try identity(for: certificate, label: label)
        guard let pin = SPKIPin(certificate: certificate) else {
            throw IdentityStoreError.certificate("stored certificate is not P-256")
        }
        return DeviceIdentity(identity: identity, certificate: certificate, pin: pin, storage: key.storage, label: label)
    }

    private struct StoredKey {
        let publicKeyHash: Data
        let storage: KeyStorage
    }

    /// The private key stored under `label` (by application tag).
    private func privateKey(label: String) throws -> StoredKey? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(scoped([
            kSecClass as String: kSecClassKey,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecAttrApplicationTag as String: Data(label.utf8),
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]) as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let attributes = result as? [String: Any],
              let hash = attributes[kSecAttrApplicationLabel as String] as? Data
        else { throw IdentityStoreError.keychain(step: "find key", status: status) }
        let token = attributes[kSecAttrTokenID as String] as? String
        return StoredKey(publicKeyHash: hash,
                         storage: token == (kSecAttrTokenIDSecureEnclave as String) ? .secureEnclave : .software)
    }

    public func create(label: String, commonName: String, preferSecureEnclave: Bool) throws -> DeviceIdentity {
        delete(label: label)
        if preferSecureEnclave {
            do {
                let identity = try create(label: label, commonName: commonName, storage: .secureEnclave)
                Log.identity.notice("Created identity \(label, privacy: .public) in the Secure Enclave")
                return identity
            } catch {
                Log.identity.error("Secure Enclave identity \(label, privacy: .public) failed (\(String(describing: error), privacy: .public)); falling back to a software key")
            }
        }
        delete(label: label)
        do {
            let identity = try create(label: label, commonName: commonName, storage: .software)
            Log.identity.notice("Created identity \(label, privacy: .public) with a software key")
            return identity
        } catch {
            Log.identity.error("Creating identity \(label, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    public func delete(label: String) {
        var statuses: [OSStatus] = []
        if let key = try? privateKey(label: label) {
            statuses.append(SecItemDelete(scoped([kSecClass as String: kSecClassCertificate,
                                                  kSecAttrPublicKeyHash as String: key.publicKeyHash]) as CFDictionary))
        }
        statuses.append(SecItemDelete(scoped([kSecClass as String: kSecClassKey,
                                              kSecAttrApplicationTag as String: Data(label.utf8)]) as CFDictionary))
        statuses.append(SecItemDelete(scoped([kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: label]) as CFDictionary))
        let failures = statuses.filter { $0 != errSecSuccess && $0 != errSecItemNotFound }
        if failures.isEmpty {
            if statuses.contains(errSecSuccess) { Log.identity.info("Deleted identity \(label, privacy: .public)") }
        } else {
            Log.identity.error("Deleting identity \(label, privacy: .public) partly failed: \(failures.map { String($0) }.joined(separator: ", "), privacy: .public)")
        }
    }

    // MARK: - Private

    private func create(label: String, commonName: String, storage: KeyStorage) throws -> DeviceIdentity {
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
            if keychain == .dataProtection {
                privateAttrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            }
        case .secureEnclave:
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &error
            ) else {
                throw IdentityStoreError.keyGeneration(String(describing: error?.takeRetainedValue()))
            }
            privateAttrs[kSecAttrAccessControl as String] = access
            attrs[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave
        }
        attrs[kSecPrivateKeyAttrs as String] = privateAttrs

        var error: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(scoped(attrs) as CFDictionary, &error) else {
            throw IdentityStoreError.keyGeneration(String(describing: error?.takeRetainedValue()))
        }

        let der: Data
        do {
            der = try CertificateFactory.selfSigned(secKey: privateKey, commonName: commonName)
        } catch {
            delete(label: label)
            throw IdentityStoreError.certificate(String(describing: error))
        }
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else {
            delete(label: label)
            throw IdentityStoreError.certificate("not a valid certificate")
        }
        var certificateAttrs: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
            kSecAttrLabel as String: label,
        ]
        if keychain == .dataProtection {
            certificateAttrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }
        let status = SecItemAdd(scoped(certificateAttrs) as CFDictionary, nil)
        guard status == errSecSuccess else {
            delete(label: label)
            throw IdentityStoreError.keychain(step: "add certificate", status: status)
        }
        let identity = try identity(for: certificate, label: label)
        guard let pin = SPKIPin(certificate: certificate) else { throw IdentityStoreError.certificate("not P-256") }
        return DeviceIdentity(identity: identity, certificate: certificate, pin: pin, storage: storage, label: label)
    }

    private func identity(for certificate: SecCertificate, label: String) throws -> SecIdentity {
        let expected = SecCertificateCopyData(certificate) as Data
        #if os(macOS)
        if keychain == .file {
            var identity: SecIdentity?
            let status = SecIdentityCreateWithCertificate(nil, certificate, &identity)
            guard status == errSecSuccess, let identity, Self.certificateData(of: identity) == expected else {
                throw IdentityStoreError.keychain(step: "create identity", status: status)
            }
            return identity
        }
        #endif
        var result: CFTypeRef?
        let status = SecItemCopyMatching(scoped([
            kSecClass as String: kSecClassIdentity,
            kSecAttrLabel as String: label,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnRef as String: true,
        ]) as CFDictionary, &result)
        guard status == errSecSuccess, let all = result as? [SecIdentity] else {
            throw IdentityStoreError.keychain(step: "find identity", status: status)
        }
        guard let match = all.first(where: { Self.certificateData(of: $0) == expected }) else {
            throw IdentityStoreError.keychain(step: "find identity (no match for our certificate)", status: errSecItemNotFound)
        }
        return match
    }

    private static func certificateData(of identity: SecIdentity) -> Data? {
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else { return nil }
        return SecCertificateCopyData(certificate) as Data
    }

    private func scoped(_ query: [String: Any]) -> [String: Any] {
        var query = query
        if keychain == .dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
            if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        }
        return query
    }
}
