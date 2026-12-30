import AgentAutomation
import AgentHost
import AgentStore
import BridgeProtocol
import Foundation
import Security
import UserNotifications

/// Automations and preferences in signed files (docs 4.15).
final class AutomationFiles: AutomationStorage, @unchecked Sendable {
    private let automations: VersionedStore<[Automation]>
    private let preferences: VersionedStore<NotificationPreferences>

    init(folder: URL = AgentPaths.applicationSupport, key: any StoreKeyProvider = KeychainStoreKey()) {
        automations = VersionedStore(name: "automations", folder: folder, schemaVersion: 1, signer: key)
        preferences = VersionedStore(name: "notifications", folder: folder, schemaVersion: 1, signer: key)
    }

    func loadAutomations() -> [Automation] {
        do {
            return try automations.load()?.value ?? []
        } catch {
            Log.app.error("Automations couldn't be loaded; starting with none: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    func saveAutomations(_ list: [Automation]) {
        do {
            try automations.save(list, revision: Int(Date().timeIntervalSince1970))
        } catch {
            Log.app.error("Automations couldn't be saved: \(String(describing: error), privacy: .public)")
        }
    }

    func loadPreferences() -> NotificationPreferences {
        do {
            return try preferences.load()?.value ?? NotificationPreferences()
        } catch {
            Log.app.error("Notification preferences couldn't be loaded; using the defaults: \(String(describing: error), privacy: .public)")
            return NotificationPreferences()
        }
    }

    func savePreferences(_ value: NotificationPreferences) {
        do {
            try preferences.save(value, revision: Int(Date().timeIntervalSince1970))
        } catch {
            Log.app.error("Notification preferences couldn't be saved: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Webhooks (docs 6.9): which exist and for which automation in
/// `webhooks.json`; each secret in the Keychain (docs 6.10).
@MainActor
@Observable
final class WebhookStore {
    struct Entry: Codable, Equatable, Identifiable {
        var id: UUID
        var automationID: UUID
    }
    struct Settings: Codable, Equatable {
        var enabled = false
        var port: UInt16 = 47801
        var hooks: [Entry] = []
    }

    private(set) var settings: Settings
    private let store: VersionedStore<Settings>
    var onChange: (() -> Void)?

    init(folder: URL = AgentPaths.applicationSupport, key: any StoreKeyProvider = KeychainStoreKey()) {
        store = VersionedStore(name: "webhooks", folder: folder, schemaVersion: 1, signer: key)
        do {
            settings = try store.load()?.value ?? Settings()
        } catch {
            Log.app.error("Webhook settings couldn't be loaded; webhooks are off: \(String(describing: error), privacy: .public)")
            settings = Settings()
        }
    }

    func setEnabled(_ on: Bool) {
        settings.enabled = on
        Log.app.notice("Webhooks turned \(on ? "on" : "off", privacy: .public)")
        save()
    }

    /// Creates a hook for an automation; returns its secret (shown once).
    func create(for automationID: UUID) -> (Entry, Data) {
        let hook = WebhookListener.Hook()
        let entry = Entry(id: hook.id, automationID: automationID)
        Self.storeSecret(hook.secret, for: hook.id)
        settings.hooks.append(entry)
        Log.app.info("Webhook \(hook.id.uuidString) created for automation \(automationID.uuidString, privacy: .public)")
        save()
        return (entry, hook.secret)
    }

    func remove(_ id: UUID) {
        settings.hooks.removeAll { $0.id == id }
        Self.deleteSecret(id)
        Log.app.info("Webhook \(id.uuidString) removed")
        save()
    }

    /// The hooks with their secrets, for the listener.
    nonisolated static func hooks(_ entries: [Entry]) -> [WebhookListener.Hook] {
        entries.compactMap { entry in secret(for: entry.id).map { WebhookListener.Hook(id: entry.id, secret: $0) } }
    }

    private func save() {
        do {
            try store.save(settings, revision: Int(Date().timeIntervalSince1970))
        } catch {
            Log.app.error("Webhook settings couldn't be saved: \(String(describing: error), privacy: .public)")
        }
        onChange?()
    }

    private nonisolated static func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.macbridge.webhooks",
         kSecAttrAccount as String: id.uuidString, kSecUseDataProtectionKeychain as String: true]
    }

    private nonisolated static func storeSecret(_ secret: Data, for id: UUID) {
        var add = query(id)
        add[kSecValueData as String] = secret
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemDelete(query(id) as CFDictionary)
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess {
            Log.app.error("Webhook secret couldn't be stored in the Keychain: OSStatus \(status, privacy: .public)")
        }
    }

    nonisolated static func secret(for id: UUID) -> Data? {
        var q = query(id)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        guard status == errSecSuccess else {
            Log.app.error("Webhook secret couldn't be read from the Keychain: OSStatus \(status, privacy: .public)")
            return nil
        }
        return result as? Data
    }

    private nonisolated static func deleteSecret(_ id: UUID) { SecItemDelete(query(id) as CFDictionary) }
}

/// Alerts on the Mac (FR-11 6a); payloads stay out unless the step set a body.
enum MacAlerts {
    static func show(_ alert: AlertRecord) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                Log.app.error("Notification permission request failed: \(String(describing: error), privacy: .public)")
            }
            guard granted else {
                Log.app.notice("Alert \(alert.kind, privacy: .public) not shown: notifications aren't allowed")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            if let body = alert.body { content.body = body }
            center.add(UNNotificationRequest(identifier: alert.id.uuidString, content: content, trigger: nil)) { error in
                if let error {
                    Log.app.error("Alert \(alert.kind, privacy: .public) couldn't be shown: \(String(describing: error), privacy: .public)")
                } else {
                    Log.app.debug("Alert \(alert.kind, privacy: .public) shown on the Mac")
                }
            }
        }
    }
}

/// Every permission, plus the unattended variants: what the Mac user's
/// own automations may use (docs 6.8: `localUser`).
enum LocalOwner {
    static let base: [PermissionID] = [.metricsRead, .processesRead, .applicationsLaunch, .mediaControl, .shortcutsExecute,
                                       .processesSignal, .developerStatusRead, .developerControl, .automationManage,
                                       .systemPower]
    static let grants: Set<PermissionID> = Set(base + base.map(PermissionID.unattended))
}
