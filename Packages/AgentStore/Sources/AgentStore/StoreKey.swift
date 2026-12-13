import CryptoKit
import Foundation
import Security

/// The key that signs stored files (docs 6.10: `devices.json` is HMAC-signed
/// with a key kept in the Keychain, so an edited file is rejected).
public protocol StoreKeyProvider: Sendable {
    /// Returns the key, creating it on first use.
    func key() throws(StoreKeyError) -> SymmetricKey
}

public enum StoreKeyError: Error, Sendable, Equatable {
    case keychain(OSStatus)
}

/// For tests and previews.
public struct InMemoryStoreKey: StoreKeyProvider {
    private let bytes: Data
    public init(_ bytes: Data = Data((0..<32).map { _ in UInt8.random(in: 0...255) })) { self.bytes = bytes }
    public func key() throws(StoreKeyError) -> SymmetricKey { SymmetricKey(data: bytes) }
}

/// A 256-bit key as a generic password in the data-protection Keychain, this
/// device only, so backups and Migration Assistant don't carry it.
public struct KeychainStoreKey: StoreKeyProvider {
    public let service: String
    public let account: String
    public let accessGroup: String?
    /// `false` only for unsigned test runs, which can't use the data-protection Keychain.
    public let dataProtection: Bool

    public init(service: String = "com.macbridge.store", account: String = "devices.hmac",
                accessGroup: String? = nil, dataProtection: Bool = true) {
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
        self.dataProtection = dataProtection
    }

    public func key() throws(StoreKeyError) -> SymmetricKey {
        var query = base()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else { throw .keychain(status) }
        var bytes = Data(count: 32)
        let random = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard random == errSecSuccess else { throw .keychain(random) }
        var add = base()
        add[kSecValueData as String] = bytes
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw .keychain(added) }
        return SymmetricKey(data: bytes)
    }

    public func delete() {
        SecItemDelete(base() as CFDictionary)
    }

    private func base() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
            if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        }
        return query
    }
}
