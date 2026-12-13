import BridgeProtocol
import BridgeSecurity
import Foundation

/// A paired device as the agent knows it (ADR-013 step 8). The device is
/// identified by its key's pin, never by its name.
public struct DeviceRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var pin: SPKIPin
    public var name: String
    public var platform: String
    public var model: String
    public var pairedAt: Date
    public var grants: [PermissionID]
    public var usbLinkKey: Data
    public var revoked: Bool

    public init(id: UUID, pin: SPKIPin, name: String, platform: String, model: String, pairedAt: Date,
                grants: [PermissionID], usbLinkKey: Data, revoked: Bool = false) {
        self.id = id
        self.pin = pin
        self.name = name
        self.platform = platform
        self.model = model
        self.pairedAt = pairedAt
        self.grants = grants
        self.usbLinkKey = usbLinkKey
        self.revoked = revoked
    }
}

/// Paired devices. The persistent, signed store (4.15) implements this in
/// AgentStore; `InMemoryDeviceRegistry` serves tests and the first slice.
public protocol DeviceRegistry: Sendable {
    func device(withPin pin: SPKIPin) async -> DeviceRecord?
    func device(id: UUID) async -> DeviceRecord?
    /// Adds a device, replacing any earlier record with the same pin (re-pairing).
    func add(_ record: DeviceRecord) async
    /// Marks a device revoked; it can't open new sessions.
    @discardableResult func revoke(_ id: UUID) async -> DeviceRecord?
    func remove(_ id: UUID) async
    func all() async -> [DeviceRecord]
}

public actor InMemoryDeviceRegistry: DeviceRegistry {
    private var records: [UUID: DeviceRecord] = [:]

    public init(_ records: [DeviceRecord] = []) {
        for record in records { self.records[record.id] = record }
    }

    public func device(withPin pin: SPKIPin) -> DeviceRecord? {
        records.values.first { $0.pin == pin }
    }

    public func device(id: UUID) -> DeviceRecord? { records[id] }

    public func add(_ record: DeviceRecord) {
        records = records.filter { $0.value.pin != record.pin }
        records[record.id] = record
    }

    @discardableResult
    public func revoke(_ id: UUID) -> DeviceRecord? {
        records[id]?.revoked = true
        return records[id]
    }

    public func remove(_ id: UUID) {
        records[id] = nil
    }

    public func all() -> [DeviceRecord] {
        records.values.sorted { $0.pairedAt < $1.pairedAt }
    }
}
