import Foundation

/// Stable wire error codes (docs 4.12). Clients switch on these; the message
/// text is only for display.
public struct ErrorCode: StringIdentifier {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

extension ErrorCode {
    // Protocol
    public static let protocolViolation: ErrorCode = "protocol.violation"
    public static let unknownOperation: ErrorCode = "protocol.unknown_operation"
    public static let invalidBody: ErrorCode = "protocol.invalid_body"
    public static let versionUnsupported: ErrorCode = "conn.version_unsupported"

    // Discovery
    public static let discoveryNoneFound: ErrorCode = "discovery.none_found"
    public static let discoveryLocalNetworkDenied: ErrorCode = "discovery.local_network_denied"

    // Pairing
    public static let pairCodeInvalid: ErrorCode = "pair.code_invalid"
    public static let pairCodeExpired: ErrorCode = "pair.code_expired"
    public static let pairRejected: ErrorCode = "pair.rejected"
    public static let pairKeyMismatch: ErrorCode = "pair.key_mismatch"

    // Connection
    public static let timeout: ErrorCode = "conn.timeout"
    public static let unreachable: ErrorCode = "conn.unreachable"
    public static let identityChanged: ErrorCode = "conn.identity_changed"
    public static let macUnavailable: ErrorCode = "conn.mac_unavailable"
    public static let sessionLimitReached: ErrorCode = "session.limit_reached"

    // Authorization
    public static let permissionNotGranted: ErrorCode = "auth.permission_not_granted"
    public static let deviceRevoked: ErrorCode = "auth.device_revoked"
    public static let deviceUnknown: ErrorCode = "auth.device_unknown"
    public static let rateLimited: ErrorCode = "auth.rate_limited"
    public static let macLocked: ErrorCode = "auth.mac_locked"
    public static let confirmationRequired: ErrorCode = "auth.confirmation_required"

    // Commands
    public static let invalidInput: ErrorCode = "cmd.invalid_input"
    public static let unsupported: ErrorCode = "cmd.unsupported"
    public static let osPermissionRequired: ErrorCode = "cmd.os_permission_required"
    public static let failed: ErrorCode = "cmd.failed"
    public static let outcomeUnknown: ErrorCode = "cmd.outcome_unknown"

    // Monitoring
    public static let metricsUnavailable: ErrorCode = "metrics.unavailable"
    public static let metricsProviderFailed: ErrorCode = "metrics.provider_failed"

    // Persistence
    public static let migrationFailed: ErrorCode = "store.migration_failed"
    public static let storeUnavailable: ErrorCode = "store.unavailable"
    public static let storeConflict: ErrorCode = "store.conflict"

    // UI definitions
    public static let rendererUnsupported: ErrorCode = "ui.renderer_unsupported"
    public static let definitionInvalid: ErrorCode = "ui.definition_invalid"
}

/// The error half of a response.
public struct WireError: Codable, Sendable, Equatable, Error {
    public var code: ErrorCode
    public var message: String          // safe to show; no internal detail
    public var retryable: Bool
    /// Machine-readable facts for the companion, e.g. the agent's protocol
    /// range on `conn.version_unsupported` (docs 4.16). Optional: older
    /// builds ignore it.
    public var details: [String: String]?

    public init(code: ErrorCode, message: String, retryable: Bool = false, details: [String: String]? = nil) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.details = details
    }
}

/// Which app needs updating when no protocol version is shared (docs 4.16).
public enum UpdateAdvice: String, Sendable, Equatable {
    case updateCompanion, updateMac, unknown

    /// Compares the two supported ranges.
    public static func advise(companion: ClosedRange<Int>, agentMin: Int?, agentMax: Int?) -> UpdateAdvice {
        guard let agentMin, let agentMax else { return .unknown }
        if companion.upperBound < agentMin { return .updateCompanion }
        if companion.lowerBound > agentMax { return .updateMac }
        return .unknown
    }
}
