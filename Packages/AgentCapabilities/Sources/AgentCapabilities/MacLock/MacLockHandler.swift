import AgentRuntime
import BridgeProtocol
import Foundation

/// Mac Lock (2026-12-29): the `system` topic and Lock / Wake / Keep Awake.
///
/// - `system.lock`: "locked" or "unlocked" (conditions); `system.lockLabel`:
///   "Locked" / "Unlocked" (the chip); `system.lockSymbol`; `system.lockDetail`:
///   "Since 10:42", "Unlock at the Mac", "".
/// - `system.display`: "on" or "off"; `system.displayText`.
/// - `system.awakeText`: what keeps the Mac awake, in one line;
///   `system.keepers`: rows `id`, `label`, `detail`.
/// - `system.keepAwake`: MacBridge is keeping it awake (the toggle).
///
/// Unlocking isn't offered: macOS only unlocks with the password, Touch ID
/// or Apple Watch. Wake turns the screen on for those.
public actor MacLockHandler: OperationHandler, StateProvider {
    public nonisolated let changes: AsyncStream<Void>
    private let changed: AsyncStream<Void>.Continuation
    private let power: MacPower

    public init(power: MacPower = MacPower()) {
        self.power = power
        (changes, changed) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        power.onChange = { [changed] in changed.yield() }
    }

    public nonisolated var topics: [String: Set<PermissionID>] { ["system": [.metricsRead]] }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.systemLock, kind: .command, permission: .systemPower, rateLimit: RateLimit(5, per: 10), apiTier: .undocumented),
            OperationPolicy(.systemWake, kind: .command, permission: .systemPower, rateLimit: RateLimit(5, per: 10)),
            OperationPolicy(.systemKeepAwake, kind: .command, permission: .systemPower, rateLimit: RateLimit(10, per: 10)),
        ]
    }

    public func availability(of op: OperationID) async -> Availability { .available }

    // MARK: - State

    public func values(for topic: String) async -> [String: StateItem] {
        guard topic == "system" else { return [:] }
        return Self.items(power.status(), now: Date())
    }

    static func items(_ status: MacPower.Status, now: Date) -> [String: StateItem] {
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        let detail: String = if status.locked {
            status.lockedSince.map { String(localized: "Since \($0.formatted(time))") } ?? String(localized: "Unlock at the Mac")
        } else { "" }
        let keepers = status.keepers.map { keeper -> [String: ParamValue] in
            ["id": .string(keeper.name), "label": .string(keeper.name), "detail": .string(keeper.detail)]
        }
        return [
            "system.lock": .text(status.locked ? "locked" : "unlocked"),
            "system.lockLabel": .text(status.locked ? String(localized: "Locked") : String(localized: "Unlocked")),
            "system.lockSymbol": .text(status.locked ? "lock.fill" : "lock.open.fill"),
            "system.lockDetail": .text(detail),
            "system.display": .text(status.displayOn ? "on" : "off"),
            "system.displayText": .text(status.displayOn ? String(localized: "Display on") : String(localized: "Display off")),
            "system.awakeText": .text(awakeText(status, time: time)),
            "system.keepers": .rows(keepers),
            "system.keepAwake": .bool(status.keptAwake),
        ]
    }

    /// "Kept awake from your iPhone until 11:42", "Kept awake by caffeinate
    /// and Music", "Can sleep when idle".
    static func awakeText(_ status: MacPower.Status, time: Date.FormatStyle) -> String {
        if status.keptAwake {
            return status.keptAwakeUntil.map { String(localized: "Kept awake until \($0.formatted(time))") }
                ?? String(localized: "Kept awake until turned off")
        }
        guard !status.keepers.isEmpty else { return String(localized: "Can sleep when idle") }
        return String(localized: "Kept awake by \(status.keepers.map(\.name).formatted(.list(type: .and)))")
    }

    // MARK: - Actions

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        let op = request.header.op
        var keepAwake: KeepAwakeRequest?
        switch op {
        case .systemLock?, .systemWake?: break
        case .systemKeepAwake?:
            guard let body = request.body(as: KeepAwakeRequest.self) else {
                throw WireError(code: .invalidInput, message: "Missing on or off.")
            }
            keepAwake = body
        default:
            throw WireError(code: .unsupported, message: "Unknown operation.")
        }
        do throws(MacPower.Failure) {
            if op == .systemLock {
                try await power.lockScreen()
            } else if op == .systemWake {
                try power.wake()
            } else if let keepAwake {
                try power.keepAwake(keepAwake.on, minutes: keepAwake.minutes)
            }
        } catch {
            throw switch error {
            case .lockFailed: WireError(code: .failed, message: "The Mac didn’t lock.")
            case .wakeFailed: WireError(code: .failed, message: "The Mac’s screen didn’t wake.")
            case .keepAwakeFailed: WireError(code: .failed, message: "The Mac can’t be kept awake right now.")
            }
        }
        changed.yield()
        return Empty()
    }
}
