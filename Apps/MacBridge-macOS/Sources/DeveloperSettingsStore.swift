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
        do {
            settings = try store.load()?.value ?? DeveloperSettings()
        } catch {
            Log.app.error("Developer settings couldn't be loaded; using the defaults: \(String(describing: error), privacy: .public)")
            settings = DeveloperSettings()
        }
    }

    func update(_ change: (inout DeveloperSettings) -> Void) {
        change(&settings)
        Log.app.info("Developer settings changed: dashboard \(self.settings.enabled ? "on" : "off", privacy: .public), \(self.settings.resultFolders.count, privacy: .public) result folders, \(self.settings.repositories.count, privacy: .public) repositories")
        do {
            try store.save(settings, revision: Int(Date().timeIntervalSince1970))
        } catch {
            Log.app.error("Developer settings couldn't be saved: \(String(describing: error), privacy: .public)")
        }
        onChange?()
    }
}
