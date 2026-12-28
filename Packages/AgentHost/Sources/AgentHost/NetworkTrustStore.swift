import AgentServer
import AgentStore
import Foundation
import Observation

/// The networks the Mac user trusts (ADR-019), kept signed in `networks.json`.
@MainActor
@Observable
final class NetworkTrustStore {
    private(set) var trust: NetworkTrust?
    @ObservationIgnored private let store: VersionedStore<NetworkTrust>

    init(folder: URL, key: any StoreKeyProvider) {
        store = VersionedStore(name: "networks", folder: folder, schemaVersion: 1, signer: key)
    }

    func load() {
        guard trust == nil else { return }
        do {
            trust = try store.load()?.value ?? .fresh()
            Log.network.info("Loaded \(self.trust?.networks.count ?? 0, privacy: .public) trusted networks; share on every network: \(self.sharesOnEveryNetwork, privacy: .public)")
        } catch {
            // An edited networks.json is refused (moved to Quarantine): start
            // with no trusted networks rather than trusting what it said.
            trust = .fresh()
            Log.network.error("Trusted networks couldn't be loaded (\(String(describing: error), privacy: .public)); starting with none")
        }
    }

    var sharesOnEveryNetwork: Bool { trust?.shareOnEveryNetwork == true }
    func isTrusted(_ network: ObservedNetwork) -> Bool { trust?.isTrusted(network) == true }
    func entry(for network: ObservedNetwork) -> TrustedNetwork? { trust?.trusted(network) }

    func add(_ network: ObservedNetwork) {
        trust?.trust(network)
        Log.network.notice("Trusted network \(self.summary(of: network), privacy: .public)")
        save()
    }

    func remove(_ fingerprint: String) {
        Log.network.notice("Removing trusted network fp \(fingerprint.prefix(8), privacy: .public)")
        trust?.remove(fingerprint)
        save()
    }

    func rename(_ fingerprint: String, to label: String) {
        Log.network.info("Renaming trusted network fp \(fingerprint.prefix(8), privacy: .public) to \(label)")
        trust?.rename(fingerprint, to: label)
        save()
    }

    func setSharesOnEveryNetwork(_ on: Bool) {
        Log.network.notice("Share on every network: \(on, privacy: .public)")
        trust?.shareOnEveryNetwork = on
        save()
    }

    /// Interface, type, router readability and a short fingerprint prefix;
    /// never the router's hardware address.
    func summary(of network: ObservedNetwork) -> String {
        let fingerprint = trust.map { String(network.fingerprint(salt: $0.salt).prefix(8)) } ?? "?"
        return "\(network.interfaceName) \(network.interfaceType) \(network.subnet), router \(network.certain ? "read" : "unreadable"), fp \(fingerprint)"
    }

    private func save() {
        guard let trust else { return }
        let revision = ((try? store.load())?.revision ?? 0) + 1
        do {
            try store.save(trust, revision: revision)
        } catch {
            Log.network.error("Saving trusted networks failed: \(String(describing: error), privacy: .public)")
        }
    }
}
