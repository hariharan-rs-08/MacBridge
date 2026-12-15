import BridgeProtocol
import BridgeSecurity
import BridgeTransport
import Foundation
import Network
import Security

/// Paired Macs on this device (docs 6.10): pins, addresses, device ID and
/// the USB link key, in the Keychain, this device only.
public protocol PairedMacStore: Sendable {
    func all() throws(CredentialError) -> [PairedMac]
    func save(_ mac: PairedMac) throws(CredentialError)
    func delete(agentID: UUID) throws(CredentialError)
}

public enum CredentialError: Error, Sendable, Equatable {
    case keychain(step: String, status: OSStatus)
    case corrupt
}

/// One generic-password item per Mac: account = agent ID, data = JSON.
public struct KeychainPairedMacStore: PairedMacStore {
    public let service: String
    public let keychain: KeychainKind
    public let accessGroup: String?

    public init(service: String = "com.macbridge.paired-macs", keychain: KeychainKind = .dataProtection, accessGroup: String? = nil) {
        self.service = service
        self.keychain = keychain
        self.accessGroup = accessGroup
    }

    public func all() throws(CredentialError) -> [PairedMac] {
        // List the accounts first, then read each item: the macOS file
        // Keychain refuses data with kSecMatchLimitAll (errSecParam).
        var query = base()
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            Log.credentials.info("Keychain: no paired Mac")
            return []
        }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            Log.credentials.error("Keychain: listing paired Macs failed (OSStatus \(status, privacy: .public))")
            throw .keychain(step: "list", status: status)
        }
        let accounts = items.compactMap { $0[kSecAttrAccount as String] as? String }
        var macs: [PairedMac] = []
        for account in accounts {
            var one = base()
            one[kSecAttrAccount as String] = account
            one[kSecReturnData as String] = true
            one[kSecMatchLimit as String] = kSecMatchLimitOne
            var data: CFTypeRef?
            guard SecItemCopyMatching(one as CFDictionary, &data) == errSecSuccess, let data = data as? Data,
                  let mac = try? Self.decoder.decode(PairedMac.self, from: data) else {
                Log.credentials.error("Keychain: skipped an unreadable paired-Mac item (agent \(account, privacy: .public))")
                continue   // a damaged item is skipped, not fatal: the user can pair that Mac again
            }
            macs.append(mac)
        }
        let count = macs.count
        Log.credentials.info("Keychain: loaded \(count, privacy: .public) paired Mac(s)")
        return macs.sorted { $0.agentName < $1.agentName }
    }

    public func save(_ mac: PairedMac) throws(CredentialError) {
        let data: Data
        do { data = try Self.encoder.encode(mac) } catch {
            Log.credentials.error("Keychain: couldn't encode the paired Mac: \(String(describing: error), privacy: .public)")
            throw .corrupt
        }
        var match = base()
        match[kSecAttrAccount as String] = mac.agentID.uuidString
        let update = SecItemUpdate(match as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess {
            Log.credentials.info("Keychain: updated paired Mac \(mac.agentID, privacy: .public)")
            return
        }
        guard update == errSecItemNotFound else {
            Log.credentials.error("Keychain: updating paired Mac failed (OSStatus \(update, privacy: .public))")
            throw .keychain(step: "update", status: update)
        }
        var add = match
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            Log.credentials.error("Keychain: saving paired Mac failed (OSStatus \(status, privacy: .public))")
            throw .keychain(step: "add", status: status)
        }
        Log.credentials.info("Keychain: saved paired Mac \(mac.agentID, privacy: .public)")
    }

    public func delete(agentID: UUID) throws(CredentialError) {
        var match = base()
        match[kSecAttrAccount as String] = agentID.uuidString
        let status = SecItemDelete(match as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            Log.credentials.error("Keychain: deleting paired Mac \(agentID, privacy: .public) failed (OSStatus \(status, privacy: .public))")
            throw .keychain(step: "delete", status: status)
        }
        Log.credentials.info("Keychain: deleted paired Mac \(agentID, privacy: .public) (\(status == errSecSuccess ? "removed" : "wasn't stored", privacy: .public))")
    }

    private func base() -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if keychain == .dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
            if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        }
        return query
    }

    static let encoder = JSONEncoder()
    static let decoder = JSONDecoder()
}

/// For tests, previews and the UI tests' fake session.
public final class InMemoryPairedMacStore: PairedMacStore, @unchecked Sendable {
    private let lock = NSLock()
    private var macs: [UUID: PairedMac] = [:]
    public init(_ macs: [PairedMac] = []) { for mac in macs { self.macs[mac.agentID] = mac } }
    public func all() throws(CredentialError) -> [PairedMac] { lock.withLock { macs.values.sorted { $0.agentName < $1.agentName } } }
    public func save(_ mac: PairedMac) throws(CredentialError) { lock.withLock { macs[mac.agentID] = mac } }
    public func delete(agentID: UUID) throws(CredentialError) { _ = lock.withLock { macs.removeValue(forKey: agentID) } }
}

/// The companion's long-lived TLS identity (docs 6.10, decision log: key
/// storage). On first use it creates a Secure Enclave key and checks once,
/// with a mutual-TLS handshake over loopback, that TLS client authentication
/// can sign with it; if not, it uses a software key, this device only.
public struct DeviceIdentityProvider: Sendable {
    public static let label = "com.macbridge.device"
    public let store: any IdentityStore
    public let label: String

    public init(store: any IdentityStore = KeychainIdentityStore(), label: String = DeviceIdentityProvider.label) {
        self.store = store
        self.label = label
    }

    public func loadOrCreate(commonName: String) async throws -> DeviceIdentity {
        if let existing = try store.load(label: label) {
            Log.credentials.info("Device identity loaded (\(existing.storage.rawValue, privacy: .public))")
            return existing
        }
        Log.credentials.notice("No device identity yet: creating one")
        let identity = try store.create(label: label, commonName: commonName, preferSecureEnclave: true)
        guard identity.storage == .secureEnclave else {
            Log.credentials.notice("Device identity created (\(identity.storage.rawValue, privacy: .public))")
            return identity
        }
        if await TLSSelfTest.clientAuthenticationWorks(with: identity.identity, serverStore: store, label: label + ".selftest") {
            Log.credentials.notice("Device identity created in the Secure Enclave; TLS self-test passed")
            return identity
        }
        Log.credentials.error("Secure Enclave key failed the TLS client-auth self-test: using a software key")
        store.delete(label: label)
        return try store.create(label: label, commonName: commonName, preferSecureEnclave: false)
    }

    /// "Remove all data": a new identity is created next time, so every Mac must pair again.
    public func reset() {
        Log.credentials.notice("Device identity deleted (reset)")
        store.delete(label: label)
    }
}

/// A mutual-TLS handshake over loopback between `client` and a temporary
/// server identity, answering: can this key sign a TLS client certificate
/// verify message? (The open question of spike S1.)
public enum TLSSelfTest {
    public static func clientAuthenticationWorks(with client: SecIdentity, serverStore: any IdentityStore, label: String) async -> Bool {
        let server: DeviceIdentity
        do {
            server = try serverStore.create(label: label, commonName: "MacBridge self-test", preferSecureEnclave: false)
        } catch {
            Log.credentials.error("TLS self-test: couldn't create the server identity: \(String(describing: error), privacy: .public)")
            return false
        }
        defer { serverStore.delete(label: label) }
        return await handshake(client: client, server: server.identity, serverPin: server.pin)
    }

    /// True when a full handshake (both certificates checked) completes and
    /// one framed byte comes back.
    public static func handshake(client: SecIdentity, server: SecIdentity, serverPin: SPKIPin, timeout: TimeInterval = 5) async -> Bool {
        let queue = DispatchQueue(label: "macbridge.selftest")
        let parameters = BridgeTLS.serverParameters(identity: server, queue: queue)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters, on: .any)
        } catch {
            Log.credentials.error("TLS self-test: loopback listener couldn't be created: \(String(describing: error), privacy: .public)")
            return false
        }
        listener.newConnectionHandler = { connection in
            let framed = NWFramedConnection(connection: connection, queue: queue)
            Task {
                for try await frame in framed.frames {
                    try await framed.send(frame)       // echo
                }
            }
        }
        let port: UInt16? = await withCheckedContinuation { continuation in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.first() { continuation.resume(returning: listener.port?.rawValue) }
                case .failed, .cancelled: if once.first() { continuation.resume(returning: nil) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        defer { listener.cancel() }
        guard let port, let nwPort = NWEndpoint.Port(rawValue: port) else {
            Log.credentials.error("TLS self-test: loopback listener didn't start")
            return false
        }
        Log.credentials.debug("TLS self-test: loopback listener on port \(port, privacy: .public)")
        let connection = NWConnection(host: "127.0.0.1", port: nwPort,
                                      using: BridgeTLS.clientParameters(identity: client, agentPin: serverPin, queue: queue))
        guard await Connector.open(connection, queue: queue, timeout: timeout) == .ready else {
            Log.credentials.error("TLS self-test: handshake didn't complete")
            return false
        }
        // TLS 1.3: the client reports ready before the server has checked its
        // certificate, so only an answer proves the server accepted it (S1).
        let framed = NWFramedConnection(connection: connection, queue: queue)
        defer { framed.close() }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do {
                    try await framed.send(Data([0x2A]))
                    for try await frame in framed.frames { return frame == Data([0x2A]) }
                } catch {}
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            Log.credentials.info("TLS self-test: \(result ? "the server accepted the client certificate" : "no echo (client certificate refused or timed out)", privacy: .public)")
            return result
        }
    }
}

final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func first() -> Bool { lock.withLock { defer { done = true }; return !done } }
}
