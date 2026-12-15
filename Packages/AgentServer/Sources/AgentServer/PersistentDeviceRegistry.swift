import AgentStore
import BridgeProtocol
import BridgeSecurity
import Foundation

/// Paired devices on disk (docs 4.15, 6.10): `devices.json`, HMAC-signed with
/// a Keychain key, written atomically after every change.
///
/// If the file can't be used (edited, unsigned, corrupt, from a newer app) the
/// registry starts empty and reports `loadProblem`; the Mac app shows it and
/// offers to restore a backup or pair again. The bad file is never overwritten
/// while the problem is shown: saving waits until `startFresh()` or a restore.
public actor PersistentDeviceRegistry: DeviceRegistry {
    public static let schemaVersion = 1

    private let store: VersionedStore<[DeviceRecord]>
    private var records: [UUID: DeviceRecord] = [:]
    private var revision = 0
    private var writable = true
    public private(set) var loadProblem: StoreLoadProblem?
    public private(set) var lastSaveError: StoreSaveError?

    public init(folder: URL, key: any StoreKeyProvider) {
        store = VersionedStore(name: "devices", folder: folder, schemaVersion: Self.schemaVersion, signer: key)
        do {
            if let loaded = try store.load() {
                for record in loaded.value { records[record.id] = record }
                revision = loaded.revision
                Log.devices.info("Loaded \(loaded.value.count, privacy: .public) paired devices (revision \(loaded.revision, privacy: .public))")
            } else {
                Log.devices.info("No device list yet; starting empty")
            }
        } catch {
            loadProblem = error
            // A newer app's file must survive; a quarantined one is already moved aside.
            if case .newerSchema = error { writable = false }
            if case .key = error { writable = false }
            let saving = writable ? "allowed" : "blocked"
            Log.devices.error("Loading devices failed: \(String(describing: error), privacy: .public); starting empty, saving \(saving, privacy: .public)")
        }
    }

    /// The user chose "Pair again": forget the problem and start an empty list.
    public func startFresh() {
        Log.devices.notice("Starting a fresh device list (dropping \(self.records.count, privacy: .public) records)")
        loadProblem = nil
        writable = true
        records = [:]
        persist()
    }

    public func device(withPin pin: SPKIPin) -> DeviceRecord? {
        records.values.first { $0.pin == pin }
    }

    public func device(id: UUID) -> DeviceRecord? { records[id] }

    public func add(_ record: DeviceRecord) {
        let before = records.count
        records = records.filter { $0.value.pin != record.pin }
        let replaced = before - records.count
        records[record.id] = record
        Log.devices.notice("Device \(record.id.uuidString, privacy: .public) added (\(record.name)), replacing \(replaced, privacy: .public) earlier records with the same key")
        persist()
    }

    @discardableResult
    public func revoke(_ id: UUID) -> DeviceRecord? {
        guard records[id] != nil else {
            Log.devices.info("Revoke ignored: device \(id.uuidString, privacy: .public) unknown")
            return nil
        }
        records[id]?.revoked = true
        Log.devices.notice("Device \(id.uuidString, privacy: .public) revoked")
        persist()
        return records[id]
    }

    public func remove(_ id: UUID) {
        guard records.removeValue(forKey: id) != nil else { return }
        Log.devices.notice("Device \(id.uuidString, privacy: .public) removed")
        persist()
    }

    /// Changes a device's grants (Phase 3 grant management).
    public func setGrants(_ grants: [PermissionID], for id: UUID) {
        guard records[id] != nil else {
            Log.devices.info("Grant change ignored: device \(id.uuidString, privacy: .public) unknown")
            return
        }
        records[id]?.grants = grants
        Log.devices.notice("Device \(id.uuidString, privacy: .public) grants now [\(grants.map(\.rawValue).joined(separator: ", "), privacy: .public)]")
        persist()
    }

    public func all() -> [DeviceRecord] {
        records.values.sorted { $0.pairedAt < $1.pairedAt }
    }

    private func persist() {
        guard writable else {
            Log.devices.error("Not saving devices: the stored list can't be overwritten while its load problem is shown")
            return
        }
        revision += 1
        do {
            try store.save(all(), revision: revision)
            lastSaveError = nil
            Log.devices.debug("Saved \(self.records.count, privacy: .public) devices (revision \(self.revision, privacy: .public))")
        } catch {
            lastSaveError = error
            Log.devices.error("saving devices failed: \(String(describing: error), privacy: .public)")
        }
    }
}
