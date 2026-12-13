import Foundation

/// One operation the agent offers, and whether this device can call it now (docs 4.1).
public struct CapabilityDescriptor: BridgeBody, Identifiable {
    public var id: OperationID
    public var version: Int                   // version of the operation's body (docs 4.16)
    public var permission: PermissionID?      // nil: any session may call it
    public var availability: Availability
    public var apiTier: APITier
    public var requiresConfirmation: Bool     // native confirmation sheet (6.7)
    public var allowedWhileLocked: Bool       // current Mac setting (4.17)

    public init(id: OperationID, version: Int = 1, permission: PermissionID?, availability: Availability,
                apiTier: APITier = .publicAPI, requiresConfirmation: Bool = false, allowedWhileLocked: Bool = true) {
        self.id = id
        self.version = version
        self.permission = permission
        self.availability = availability
        self.apiTier = apiTier
        self.requiresConfirmation = requiresConfirmation
        self.allowedWhileLocked = allowedWhileLocked
    }
}

/// Unknown values from a newer agent decode to `.unsupported`.
public enum Availability: String, Codable, Sendable {
    case available
    case permissionRequired      // the Mac user hasn't granted it to this device
    case osPermissionRequired    // a macOS privacy permission is missing
    case disabled                // turned off in the Mac's settings
    case unsupported             // this Mac or macOS version can't provide it

    public init(from decoder: Decoder) throws {
        self = Availability(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unsupported
    }
}

/// ADR-018 tiers. Unknown values decode to `.undocumented` (treated as experimental).
public enum APITier: String, Codable, Sendable {
    case publicAPI, documentedTool, undocumented

    public init(from decoder: Decoder) throws {
        self = APITier(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .undocumented
    }
}
