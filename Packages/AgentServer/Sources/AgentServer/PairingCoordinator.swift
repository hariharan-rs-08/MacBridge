import BridgeCore
import BridgeProtocol
import BridgeSecurity
import Foundation
import Security

/// What the Mac's approval window shows (UX flow M4).
public struct PendingApproval: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let deviceName: String
    public let platform: String
    public let model: String
    public let comparisonCode: String
    public let devicePin: SPKIPin
    /// The claim came over the USB cable: on the loopback listener, which
    /// only USB pipes are spliced into (ADR-016). Decided by the Mac from the
    /// connection, never from anything the device says. The Mac then asks
    /// "Allow this device?" without the comparison code: the cable is the
    /// proof of presence. TLS pinning and the approval itself are unchanged.
    public var overUSB: Bool = false
}

public enum PairingFailure: Error, Equatable, Sendable {
    case noWindow           // no pairing code is on screen
    case codeInvalid
    case codeExpired
    case tooManyAttempts    // 10 wrong codes: the window closed
    case noClaim            // pair.result without an accepted claim from this device
    case rejected           // the Mac user said the codes don't match
    case timedOut           // nobody approved within the approval timeout

    public var wireCode: ErrorCode {
        switch self {
        case .noWindow, .codeInvalid, .tooManyAttempts, .noClaim: .pairCodeInvalid
        case .codeExpired, .timedOut: .pairCodeExpired
        case .rejected: .pairRejected
        }
    }
}

/// The agent's side of pairing (ADR-013): one pairing window with a one-time
/// code, a claim checked against it, the comparison code, the Mac user's
/// decision, and the device record that approval creates.
public actor PairingCoordinator {
    public struct Settings: Sendable {
        public var codeLifetime: TimeInterval = 300
        public var approvalTimeout: TimeInterval = 120
        public var maxWrongCodes = 10
        public var defaultGrants: [PermissionID] = ["system.metrics.read"]
        public init() {}
    }

    private enum Window {
        case closed
        case open(code: PairingCode, openedAt: TimeInterval, wrong: Int)
    }

    private enum Decision {
        case approved(PairResult)
        case failed(PairingFailure)
    }

    private struct Claim {
        let approval: PendingApproval
        let request: PairClaim
        var decision: Decision?
        var waiters: [CheckedContinuation<PairResult, Error>] = []
    }

    public let agentID: UUID
    public let agentPin: SPKIPin
    private let registry: any DeviceRegistry
    private let clock: any BridgeClock
    private let settings: Settings
    private let onApprovalRequest: @Sendable (PendingApproval) -> Void

    private var window: Window = .closed
    private var claims: [SPKIPin: Claim] = [:]

    public init(agentID: UUID, agentPin: SPKIPin, registry: any DeviceRegistry, clock: any BridgeClock = SystemClock(),
                settings: Settings = Settings(), onApprovalRequest: @escaping @Sendable (PendingApproval) -> Void) {
        self.agentID = agentID
        self.agentPin = agentPin
        self.registry = registry
        self.clock = clock
        self.settings = settings
        self.onApprovalRequest = onApprovalRequest
    }

    public var approvalTimeout: TimeInterval { settings.approvalTimeout }
    public var codeLifetime: TimeInterval { settings.codeLifetime }

    /// "Pair a device": a fresh code, replacing any earlier one.
    public func open() -> PairingCode {
        let code = PairingCode.random()
        window = .open(code: code, openedAt: clock.now, wrong: 0)
        Log.pairing.notice("Pairing window opened (code valid \(Int(self.settings.codeLifetime), privacy: .public) s)")
        return code
    }

    public func close() {
        if case .open = window { Log.pairing.info("Pairing window closed") }
        window = .closed
    }

    public var isOpen: Bool {
        guard case let .open(_, openedAt, _) = window else { return false }
        return clock.now - openedAt <= settings.codeLifetime
    }

    /// A `pair.claim` from a device whose key (from TLS) is `devicePin`.
    public func claim(_ request: PairClaim, devicePin: SPKIPin, overUSB: Bool = false) throws(PairingFailure) -> PendingApproval {
        guard case let .open(code, openedAt, wrong) = window else {
            Log.pairing.error("pair.claim refused: no pairing window is open")
            throw .noWindow
        }
        if clock.now - openedAt > settings.codeLifetime {
            window = .closed
            Log.pairing.notice("Pairing window expired; pair.claim refused")
            throw .codeExpired
        }
        guard let given = PairingCode(text: request.code), given.matches(code) else {
            if wrong + 1 >= settings.maxWrongCodes {
                window = .closed
                Log.pairing.error("Pairing window closed after \(wrong + 1, privacy: .public) wrong codes")
                throw .tooManyAttempts
            }
            window = .open(code: code, openedAt: openedAt, wrong: wrong + 1)
            Log.pairing.error("pair.claim refused: wrong code (\(wrong + 1, privacy: .public) of \(self.settings.maxWrongCodes, privacy: .public))")
            throw .codeInvalid
        }
        window = .closed   // single use

        let approval = PendingApproval(
            id: UUID(),
            deviceName: Self.clean(request.deviceName, fallback: "Unnamed device"),
            platform: Self.clean(request.platform, fallback: "?"),
            model: Self.clean(request.model, fallback: "?"),
            comparisonCode: ComparisonCode.compute(code: code, agent: agentPin, device: devicePin),
            devicePin: devicePin,
            overUSB: overUSB
        )
        claims[devicePin] = Claim(approval: approval, request: request)
        let id = approval.id
        Log.pairing.notice("pair.claim accepted\(overUSB ? " over USB" : "", privacy: .public); waiting for approval \(id.uuidString, privacy: .public) of \(approval.deviceName) (\(approval.platform) \(approval.model))")
        let timeout = settings.approvalTimeout
        Task { [clock] in
            try? await clock.sleep(for: timeout)
            await self.decide(id, .failed(.timedOut))
        }
        onApprovalRequest(approval)
        return approval
    }

    /// The Mac user confirmed the codes match. Creates the device record.
    @discardableResult
    public func approve(_ id: UUID) async -> Bool {
        guard let (pin, claim) = claims.first(where: { $0.value.approval.id == id }), claim.decision == nil else {
            Log.pairing.info("Approve ignored: approval \(id.uuidString, privacy: .public) is unknown or already decided")
            return false
        }
        var key = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, key.count, &key)
        guard status == errSecSuccess else {
            // Never pair with a predictable (all-zero) USB link key.
            Log.pairing.fault("SecRandomCopyBytes failed (\(status, privacy: .public)) making the USB link key; approval not completed")
            return false
        }
        let record = DeviceRecord(id: UUID(), pin: pin, name: claim.approval.deviceName, platform: claim.approval.platform,
                                  model: claim.approval.model, pairedAt: Date(), grants: settings.defaultGrants,
                                  usbLinkKey: Data(key))
        await registry.add(record)
        Log.pairing.notice("Approval \(id.uuidString, privacy: .public) approved: device \(record.id.uuidString, privacy: .public) paired with \(record.grants.count, privacy: .public) grants")
        decide(id, .approved(PairResult(agentID: agentID, deviceID: record.id, grants: record.grants, usbLinkKey: record.usbLinkKey)))
        return true
    }

    /// The Mac user said the codes don't match (or cancelled).
    @discardableResult
    public func reject(_ id: UUID) -> Bool {
        guard claims.contains(where: { $0.value.approval.id == id && $0.value.decision == nil }) else {
            Log.pairing.info("Reject ignored: approval \(id.uuidString, privacy: .public) is unknown or already decided")
            return false
        }
        Log.pairing.notice("Approval \(id.uuidString, privacy: .public) rejected on the Mac")
        decide(id, .failed(.rejected))
        return true
    }

    /// Answers `pair.result`: waits for the decision on this device's claim.
    public func result(for devicePin: SPKIPin) async throws -> PairResult {
        guard let claim = claims[devicePin] else {
            Log.pairing.error("pair.result refused: no accepted claim from this device")
            throw PairingFailure.noClaim
        }
        if let decision = claim.decision {
            claims[devicePin] = nil
            return try Self.unwrap(decision)
        }
        return try await withCheckedThrowingContinuation { continuation in
            claims[devicePin]?.waiters.append(continuation)
        }
    }

    private func decide(_ id: UUID, _ decision: Decision) {
        guard let pin = claims.first(where: { $0.value.approval.id == id })?.key,
              var claim = claims[pin], claim.decision == nil else { return }
        if case .failed(.timedOut) = decision {
            Log.pairing.notice("Approval \(id.uuidString, privacy: .public) timed out: nobody answered on the Mac")
        }
        claim.decision = decision
        let waiters = claim.waiters
        claim.waiters = []
        if waiters.isEmpty {
            claims[pin] = claim          // kept until the device asks
        } else {
            claims[pin] = nil
            for waiter in waiters { waiter.resume(with: Result { try Self.unwrap(decision) }) }
        }
    }

    private static func unwrap(_ decision: Decision) throws -> PairResult {
        switch decision {
        case let .approved(result): return result
        case let .failed(failure): throw failure
        }
    }

    /// Names come from the device: shown in quotes, never trusted (UX M4).
    private static func clean(_ text: String, fallback: String) -> String {
        let cleaned = String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? fallback : String(cleaned.prefix(64))
    }
}
