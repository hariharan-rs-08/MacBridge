import AgentStore
import BridgeProtocol
import Foundation
import Observation

/// The Mac user's "allowed while locked" switches (requirements 2.4), kept
/// signed in `locked.json`.
@MainActor
@Observable
final class LockedScreenSettings {
    static let defaults: [PermissionID: Bool] = [
        .metricsRead: true, .processesRead: true, .mediaControl: true, .developerStatusRead: true,
        .applicationsLaunch: false, .shortcutsExecute: false, .processesSignal: false, .developerControl: false,
        // Wake is what a locked Mac needs; Lock does nothing more there.
        .systemPower: true,
    ]

    /// The switches the Mac user changed, by permission.
    private(set) var changed: [String: Bool] = [:]
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private let store: VersionedStore<[String: Bool]>

    init(folder: URL, key: any StoreKeyProvider) {
        store = VersionedStore(name: "locked", folder: folder, schemaVersion: 1, signer: key)
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        do {
            changed = try store.load()?.value ?? [:]
        } catch {
            Log.controller.error("Locked-screen settings couldn't be loaded (\(String(describing: error), privacy: .public)); using defaults")
        }
    }

    func isAllowed(_ permission: PermissionID) -> Bool {
        changed[permission.rawValue] ?? Self.defaults[permission] ?? false
    }

    func set(_ permission: PermissionID, _ allowed: Bool) {
        load()
        changed[permission.rawValue] = allowed
        Log.controller.notice("Allowed while locked: \(permission.rawValue, privacy: .public) = \(allowed, privacy: .public)")
        do {
            try store.save(changed, revision: Int(Date().timeIntervalSince1970))
        } catch {
            Log.controller.error("Saving locked-screen settings failed: \(String(describing: error), privacy: .public)")
        }
    }
}
