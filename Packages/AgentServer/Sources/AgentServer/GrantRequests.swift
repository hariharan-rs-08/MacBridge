import AgentRuntime
import BridgeCore
import BridgeProtocol
import Foundation

/// A device asking for a permission (docs 6.6), shown on the Mac.
public struct GrantRequestEvent: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let deviceID: UUID
    public let permission: PermissionID
    public let expiresAt: TimeInterval
}

/// `grants.request`: at most 3 pending per device, each expiring after 10
/// minutes; nothing changes until the Mac user answers.
public actor GrantRequests: OperationHandler {
    /// Permissions a device may ask for (requirements 2.4).
    public static let requestable: Set<PermissionID> = [
        .metricsRead, .processesRead, .applicationsLaunch, .mediaControl, .shortcutsExecute, .processesSignal,
        .developerStatusRead, .developerControl, .systemPower,
    ]

    private let clock: any BridgeClock
    private let onRequest: @Sendable (GrantRequestEvent) -> Void
    private var pending: [UUID: GrantRequestEvent] = [:]

    public init(clock: any BridgeClock = SystemClock(), onRequest: @escaping @Sendable (GrantRequestEvent) -> Void) {
        self.clock = clock
        self.onRequest = onRequest
    }

    public nonisolated var policies: [OperationPolicy] {
        [OperationPolicy(.grantsRequest, kind: .read, permission: nil, rateLimit: RateLimit(5, per: 60))]
    }

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        guard let body = request.body(as: GrantRequest.self), Self.requestable.contains(body.permission), let device = context.deviceID else {
            Log.rpc.error("grants.request refused: unknown or unrequestable permission")
            throw WireError(code: .invalidInput, message: "Unknown permission.")
        }
        guard !context.grants.contains(body.permission) else {
            Log.rpc.info("grants.request for \(body.permission.rawValue, privacy: .public) from \(device.uuidString, privacy: .public): already granted")
            return Empty()
        }
        expire()
        let mine = pending.values.filter { $0.deviceID == device }
        if mine.contains(where: { $0.permission == body.permission }) {
            Log.rpc.info("grants.request for \(body.permission.rawValue, privacy: .public) from \(device.uuidString, privacy: .public): already waiting")
            return Empty()
        }
        guard mine.count < 3 else {
            Log.rpc.error("grants.request from \(device.uuidString, privacy: .public) refused: \(mine.count, privacy: .public) requests already waiting")
            throw WireError(code: .rateLimited, message: "Wait for the Mac to answer your other requests.", retryable: true)
        }
        let event = GrantRequestEvent(id: UUID(), deviceID: device, permission: body.permission, expiresAt: clock.now + 600)
        pending[event.id] = event
        Log.rpc.notice("Device \(device.uuidString, privacy: .public) asks for \(body.permission.rawValue, privacy: .public) (request \(event.id.uuidString, privacy: .public))")
        onRequest(event)
        return Empty()
    }

    /// The request if it is still waiting, removed (the Mac user answered).
    public func take(_ id: UUID) -> GrantRequestEvent? {
        expire()
        return pending.removeValue(forKey: id)
    }

    public var waiting: [GrantRequestEvent] {
        expire()
        return pending.values.sorted { $0.expiresAt < $1.expiresAt }
    }

    private func expire() {
        let now = clock.now
        pending = pending.filter { $0.value.expiresAt > now }
    }
}
