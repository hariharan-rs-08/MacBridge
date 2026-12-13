import AgentStore
import BridgeProtocol
import BridgeSecurity
import Foundation
import os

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
    private let log = Logger(subsystem: "com.macbridge.agent", category: "devices")

    public init(folder: URL, key: any StoreKeyProvider) {
        store = VersionedStore(name: "devices", folder: folder, schemaVersion: Self.schemaVersion, signer: key)
        do {
            if let loaded = try store.load() {
                for record in loaded.value { records[record.id] = record }
                revision = loaded.revision
            }
        } catch {
            loadProblem = error
            // A newer app's file must survive; a quarantined one is already moved aside.
            if case .newerSchema = error { writable = false }
            if case .key = error { writable = false }
        }
    }

    /// The user chose "Pair again": forget the problem and start an empty list.
    public func startFresh() {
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
        records = records.filter { $0.value.pin != record.pin }
        records[record.id] = record
        persist()
    }

    @discardableResult
    public func revoke(_ id: UUID) -> DeviceRecord? {
        guard records[id] != nil else { return nil }
        records[id]?.revoked = true
        persist()
        return records[id]
    }

    public func remove(_ id: UUID) {
        guard records.removeValue(forKey: id) != nil else { return }
        persist()
    }

    /// Changes a device's grants (Phase 3 grant management).
    public func setGrants(_ grants: [PermissionID], for id: UUID) {
        guard records[id] != nil else { return }
        records[id]?.grants = grants
        persist()
    }

    public func all() -> [DeviceRecord] {
        records.values.sorted { $0.pairedAt < $1.pairedAt }
    }

    private func persist() {
        guard writable else { return }
        revision += 1
        do {
            try store.save(all(), revision: revision)
            lastSaveError = nil
        } catch {
            lastSaveError = error
            log.error("saving devices failed: \(String(describing: error), privacy: .public)")
        }
    }
}
