import BridgeSecurity
import Foundation
import Security

/// An `IdentityStore` without a Keychain: hands out the bundled test
/// identities in order (agent, then stranger, then device), so a "new
/// identity" really has a different key.
public final class InMemoryIdentityStore: IdentityStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: DeviceIdentity] = [:]
    private var next: [TestIdentities.Name]

    public init(order: [TestIdentities.Name] = [.agent, .stranger, .device]) {
        next = order
    }

    public func load(label: String) throws -> DeviceIdentity? {
        lock.withLock { stored[label] }
    }

    public func create(label: String, commonName: String, preferSecureEnclave: Bool) throws -> DeviceIdentity {
        try lock.withLock {
            guard !next.isEmpty else { throw IdentityStoreError.keyGeneration("no more test identities") }
            let test = TestIdentities.load(next.removeFirst())
            var certificate: SecCertificate?
            SecIdentityCopyCertificate(test.identity, &certificate)
            let identity = DeviceIdentity(identity: test.identity, certificate: certificate!, pin: test.pin,
                                          storage: .software, label: label)
            stored[label] = identity
            return identity
        }
    }

    public func delete(label: String) {
        _ = lock.withLock { stored.removeValue(forKey: label) }
    }
}
