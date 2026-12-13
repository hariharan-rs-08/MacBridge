import Foundation

// MARK: - Session (session.hello)

/// Companion → agent, first message of every session (ADR-014, docs 4.16).
public struct Hello: BridgeBody {
    public var protocolVersions: VersionRange
    public var rendererLevel: Int
    public var primitives: [String]
    public var locale: String
    public var appVersion: String

    public init(protocolVersions: VersionRange = VersionRange(ProtocolVersion.supported),
                rendererLevel: Int = ProtocolVersion.rendererLevel, primitives: [String],
                locale: String, appVersion: String) {
        self.protocolVersions = protocolVersions
        self.rendererLevel = rendererLevel
        self.primitives = primitives
        self.locale = locale
        self.appVersion = appVersion
    }
}

/// Agent → companion: the chosen version, who the agent is, and what it offers.
public struct Welcome: BridgeBody {
    public var protocolVersion: Int
    public var agentID: UUID
    public var instanceID: UUID           // new on every agent start (docs 4.7 retry rule)
    public var agentName: String
    public var agentVersion: String
    public var grants: [PermissionID]
    public var capabilities: [CapabilityDescriptor]

    public init(protocolVersion: Int, agentID: UUID, instanceID: UUID, agentName: String,
                agentVersion: String, grants: [PermissionID], capabilities: [CapabilityDescriptor]) {
        self.protocolVersion = protocolVersion
        self.agentID = agentID
        self.instanceID = instanceID
        self.agentName = agentName
        self.agentVersion = agentVersion
        self.grants = grants
        self.capabilities = capabilities
    }
}

/// `{"min": 1, "max": 2}`.
public struct VersionRange: Codable, Sendable, Equatable {
    public var min: Int
    public var max: Int

    public init(_ range: ClosedRange<Int>) { min = range.lowerBound; max = range.upperBound }

    public var range: ClosedRange<Int>? { min <= max ? min...max : nil }

    /// The highest version both sides support, if any.
    public func highestCommon(with other: ClosedRange<Int>) -> Int? {
        guard let mine = range else { return nil }
        let low = Swift.max(mine.lowerBound, other.lowerBound)
        let high = Swift.min(mine.upperBound, other.upperBound)
        return low <= high ? high : nil
    }
}

// MARK: - Pairing (pair.claim, pair.result)

/// Companion → agent. The device's public key is taken from the TLS session,
/// never from this body (ADR-013).
public struct PairClaim: BridgeBody {
    public var code: String
    public var deviceName: String
    public var platform: String           // "iOS", "iPadOS"
    public var model: String

    public init(code: String, deviceName: String, platform: String, model: String) {
        self.code = code
        self.deviceName = deviceName
        self.platform = platform
        self.model = model
    }
}

/// Agent → companion: the claim was accepted and waits for approval on the Mac.
public struct PairPending: BridgeBody {
    public var comparisonCode: String     // 6 digits, shown on both screens
    public var approvalTimeoutSeconds: Int

    public init(comparisonCode: String, approvalTimeoutSeconds: Int) {
        self.comparisonCode = comparisonCode
        self.approvalTimeoutSeconds = approvalTimeoutSeconds
    }
}

/// Agent → companion, answering `pair.result` once the Mac user approves.
/// A rejection or timeout is an error response (`pair.rejected`, `pair.code_expired`).
public struct PairResult: BridgeBody {
    public var agentID: UUID
    public var deviceID: UUID
    public var grants: [PermissionID]
    public var usbLinkKey: Data           // 32 bytes, base64 on the wire (ADR-016)

    public init(agentID: UUID, deviceID: UUID, grants: [PermissionID], usbLinkKey: Data) {
        self.agentID = agentID
        self.deviceID = deviceID
        self.grants = grants
        self.usbLinkKey = usbLinkKey
    }
}

// MARK: - Capabilities (capabilities.list)

public struct CapabilityList: BridgeBody {
    public var capabilities: [CapabilityDescriptor]
    public init(capabilities: [CapabilityDescriptor]) { self.capabilities = capabilities }
}

// MARK: - Heartbeat and goodbye

/// Sent every 10 s by both sides. The agent includes its clock (docs 4.11).
public struct Heartbeat: BridgeBody {
    public var agentTime: Date?
    public init(agentTime: Date? = nil) { self.agentTime = agentTime }
}

/// A planned close, so the other side doesn't treat it as a failure (FR-01).
public struct Goodbye: BridgeBody {
    public var reason: GoodbyeReason
    public var message: String?

    public init(reason: GoodbyeReason, message: String? = nil) {
        self.reason = reason
        self.message = message
    }
}

/// Why a session is closing. Unknown reasons from a newer peer decode to
/// `.unknown` and are treated like `restarting`.
public enum GoodbyeReason: Sendable, Equatable, Hashable, Codable {
    case restarting, sleeping, userSwitched, paused, revoked, transportSwitch, backgrounding, protocolViolation
    case unknown(String)

    private static let known: [String: GoodbyeReason] = [
        "restarting": .restarting, "sleeping": .sleeping, "userSwitched": .userSwitched, "paused": .paused,
        "revoked": .revoked, "transportSwitch": .transportSwitch, "backgrounding": .backgrounding,
        "protocolViolation": .protocolViolation,
    ]

    public var rawValue: String {
        switch self {
        case .restarting: "restarting"
        case .sleeping: "sleeping"
        case .userSwitched: "userSwitched"
        case .paused: "paused"
        case .revoked: "revoked"
        case .transportSwitch: "transportSwitch"
        case .backgrounding: "backgrounding"
        case .protocolViolation: "protocolViolation"
        case let .unknown(value): value
        }
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self.known[value] ?? .unknown(value)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
