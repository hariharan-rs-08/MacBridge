import AgentCapabilities
import AgentHost
import AgentStore
import Foundation
import Observation

/// The developer dashboard's settings (feature flag, folders) in a signed
/// `developer.json`.
@MainActor
@Observable
final class DeveloperSettingsStore {
    private(set) var settings: DeveloperSettings
    private let store: VersionedStore<DeveloperSettings>
    var onChange: (() -> Void)?

    init(folder: URL = AgentPaths.applicationSupport, key: any StoreKeyProvider = KeychainStoreKey()) {
        store = VersionedStore(name: "developer", folder: folder, schemaVersion: 1, signer: key)
        settings = (try? store.load()?.value) ?? DeveloperSettings()
    }

    func update(_ change: (inout DeveloperSettings) -> Void) {
        change(&settings)
        try? store.save(settings, revision: Int(Date().timeIntervalSince1970))
        onChange?()
    }
}
