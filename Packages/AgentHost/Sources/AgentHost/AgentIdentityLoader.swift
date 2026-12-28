import AgentStore
import BridgeSecurity
import Foundation

/// Loads the agent's identity, or makes one (docs 6.10): the key in the
/// Keychain, and `agent.json` with the agent ID and the Mac it belongs to.
struct AgentIdentityLoader {
    struct Loaded {
        let identity: DeviceIdentity
        let agentID: UUID
        /// The Mac's hardware changed: a new key was made, and paired devices
        /// must pair again.
        let renewed: Bool
    }

    let folder: URL
    let store: any IdentityStore
    let label: String
    let commonName: String
    let hardwareUUID: String?

    func load() throws -> Loaded {
        let file = VersionedStore<AgentRecord>(name: "agent", folder: folder, schemaVersion: 1)
        if hardwareUUID == nil { Log.identity.error("Hardware UUID unavailable; hardware binding can't be checked") }
        var record: AgentRecord?
        do {
            record = try file.load()?.value
        } catch {
            Log.identity.error("agent.json couldn't be loaded: \(String(describing: error), privacy: .public)")
        }
        var saved = try store.load(label: label)

        // 6.10: a different Mac (restored backup, Migration Assistant) gets a
        // new identity, and its paired devices must pair again.
        var renewed = false
        if let bound = record?.hardwareUUID, let hardwareUUID, bound != hardwareUUID {
            Log.identity.notice("Hardware changed since the identity was made; renewing it, paired devices must pair again")
            store.delete(label: label)
            saved = nil
            record = nil
            renewed = true
            removeDeviceList()
        }
        if let record, let saved {
            Log.identity.info("Agent \(record.agentID.uuidString, privacy: .public) ready, key in \(saved.storage.rawValue, privacy: .public)")
            return Loaded(identity: saved, agentID: record.agentID, renewed: renewed)
        }
        let identity = try saved ?? store.create(label: label, commonName: commonName, preferSecureEnclave: true)
        let new = AgentRecord(agentID: record?.agentID ?? UUID(), hardwareUUID: hardwareUUID)
        do {
            try file.save(new, revision: 1)
        } catch {
            Log.identity.error("Saving agent.json failed: \(String(describing: error), privacy: .public)")
        }
        Log.identity.info("Agent \(new.agentID.uuidString, privacy: .public) ready, key in \(identity.storage.rawValue, privacy: .public)")
        return Loaded(identity: identity, agentID: new.agentID, renewed: renewed)
    }

    private func removeDeviceList() {
        do {
            try FileManager.default.removeItem(at: folder.appendingPathComponent("devices.json"))
        } catch CocoaError.fileNoSuchFile {
            // nothing to remove
        } catch {
            Log.identity.error("Removing the old device list failed: \(String(describing: error), privacy: .public)")
        }
    }
}
