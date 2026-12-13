import AgentCapabilities
import AgentHost
import AgentStore
import Foundation
import Observation

/// The Mac user's allowlists (docs 6.7) in a signed `controls.json`.
@MainActor
@Observable
final class ControlSettingsStore {
    private(set) var settings: ControlSettings
    private let store: VersionedStore<ControlSettings>
    var onChange: (() -> Void)?

    /// Apps offered at first (decision log: common Apple apps, if installed).
    static let firstApps = ["com.apple.Safari", "com.apple.Music", "com.apple.Notes", "com.apple.mail", "com.apple.iCal"]

    init(folder: URL = AgentPaths.applicationSupport, key: any StoreKeyProvider = KeychainStoreKey()) {
        store = VersionedStore(name: "controls", folder: folder, schemaVersion: 1, signer: key)
        settings = (try? store.load()?.value) ?? ControlSettings(launchableApps: Self.firstApps, shortcuts: [])
    }

    func setLaunchableApps(_ apps: [String]) {
        settings.launchableApps = apps
        save()
    }

    func setShortcut(_ name: String, allowed: Bool) {
        settings.shortcuts.removeAll { $0 == name }
        if allowed { settings.shortcuts.append(name) }
        settings.shortcuts.sort()
        save()
    }

    private func save() {
        try? store.save(settings, revision: Int(Date().timeIntervalSince1970))
        onChange?()
    }
}
