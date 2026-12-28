import BridgeCore
import BridgeProtocol
import Foundation

/// Protocols shared by the agent's packages (docs 3.4, 4.4). Feature
/// packages implement `OperationHandler`; the Mac app registers them with the
/// server's router, so the server never imports a feature package.
public enum AgentRuntimeModule {
    public static let name = "AgentRuntime"
}

/// Who is asking (docs 4.4, 6.8).
public enum Principal: Sendable, Hashable {
    case device(UUID)
    case automation(id: UUID, owner: UUID)
    case localUser
}

/// How the router treats one operation (docs 4.7).
public struct OperationPolicy: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case read       // no state change: no audit, read rate limit
        case command    // changes state: audited, idempotency key honoured, command rate limit
    }

    public var op: OperationID
    public var kind: Kind
    /// nil: any authenticated device may call it.
    public var permission: PermissionID?
    /// Default for the Mac's per-capability setting (4.17).
    public var allowedWhileLocked: Bool
    /// The request must carry `confirmed: true` from the native sheet (6.7).
    public var requiresConfirmation: Bool
    /// Extra limit for this operation, on top of the read/command limits.
    public var rateLimit: RateLimit?
    /// A slider's operation, sent several times a second while dragging.
    /// It is counted against its own limit (`rateLimit`, or
    /// `continuousLimit`) instead of the command limit, so a drag can't
    /// lock out the device's other commands.
    public var continuous: Bool
    public var apiTier: APITier
    public var version: Int

    /// 10 updates a second, twice what a companion's slider sends.
    public static let continuousLimit = RateLimit(100, per: 10)

    public init(_ op: OperationID, kind: Kind, permission: PermissionID?, allowedWhileLocked: Bool = true,
                requiresConfirmation: Bool = false, rateLimit: RateLimit? = nil, continuous: Bool = false,
                apiTier: APITier = .publicAPI, version: Int = 1) {
        self.continuous = continuous
        self.op = op
        self.kind = kind
        self.permission = permission
        self.allowedWhileLocked = allowedWhileLocked
        self.requiresConfirmation = requiresConfirmation
        self.rateLimit = rateLimit
        self.apiTier = apiTier
        self.version = version
    }
}

public struct RateLimit: Sendable, Equatable {
    public var count: Int
    public var per: TimeInterval
    public init(_ count: Int, per: TimeInterval) {
        self.count = count
        self.per = per
    }
}

/// What a handler knows about the request beyond its body.
public struct RequestContext: Sendable {
    public let principal: Principal
    public let deviceID: UUID?
    public let grants: Set<PermissionID>
    public let requestID: UUID
    public let instanceID: UUID
    /// Uptime seconds by which the answer is useless (from `deadlineMs`).
    public let deadline: TimeInterval?

    public init(principal: Principal, deviceID: UUID?, grants: Set<PermissionID>, requestID: UUID, instanceID: UUID,
                deadline: TimeInterval?) {
        self.principal = principal
        self.deviceID = deviceID
        self.grants = grants
        self.requestID = requestID
        self.instanceID = instanceID
        self.deadline = deadline
    }
}

/// Whether an operation can run on this Mac right now (macOS permission,
/// hardware, settings), independent of the device's grants.
public protocol AvailabilityReporting: Sendable {
    func availability(of op: OperationID) async -> Availability
}

/// Implemented in feature packages (docs 4.4).
public protocol OperationHandler: AvailabilityReporting {
    var policies: [OperationPolicy] { get }
    /// Runs one request whose body has been decoded and validated by type.
    /// Throw `WireError` for an answer the companion should show.
    func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody
    /// For an operation whose availability is `.osPermissionRequired`: the
    /// macOS permission's name as System Settings shows it ("Accessibility").
    /// The handler may also ask macOS to prompt for it.
    func missingOSPermission(for op: OperationID) async -> String?
}

extension OperationHandler {
    public func availability(of op: OperationID) async -> Availability { .available }
    public func missingOSPermission(for op: OperationID) async -> String? { nil }
}

/// One audited operation (docs 6.6). Redacted: no parameters, only what
/// happened, who asked and the outcome.
public struct AuditEntry: Codable, Sendable, Equatable {
    public var time: Date
    public var principal: String           // "device:<uuid>", "automation:<uuid>", "local"
    public var op: OperationID
    public var outcome: String             // "ok" or an error code
    public var detail: String?             // short, safe summary chosen by the handler

    public init(time: Date, principal: String, op: OperationID, outcome: String, detail: String? = nil) {
        self.time = time
        self.principal = principal
        self.op = op
        self.outcome = outcome
        self.detail = detail
    }
}

public protocol AuditSink: Sendable {
    func record(_ entry: AuditEntry) async
}

/// An audit log that can be shown (the Mac app's viewer).
public protocol AuditReading: AuditSink {
    /// The newest entries, newest first.
    func recent() async -> [AuditEntry]
}

/// Keeps entries in memory; tests and the first slice.
public actor InMemoryAuditSink: AuditReading {
    public private(set) var entries: [AuditEntry] = []
    public init() {}
    public func record(_ entry: AuditEntry) { entries.append(entry) }
    public func recent() -> [AuditEntry] { entries.reversed() }
}

/// The Mac's session state (docs 4.17).
public enum EnvironmentEvent: Sendable, Equatable {
    case willSleep, didWake
    case userSwitchedOut, userSwitchedIn
    case screenLocked, screenUnlocked
}

public protocol SessionEnvironment: Sendable {
    var isActiveConsoleUser: Bool { get async }
    /// True when unknown (4.17: assume locked).
    var isScreenLocked: Bool { get async }
    var events: AsyncStream<EnvironmentEvent> { get }
}

/// A fixed environment: tests, and before the real one starts.
public final class StaticSessionEnvironment: SessionEnvironment, @unchecked Sendable {
    private let lock = NSLock()
    private var active: Bool
    private var locked: Bool
    public let events: AsyncStream<EnvironmentEvent>
    private let continuation: AsyncStream<EnvironmentEvent>.Continuation

    public init(activeConsoleUser: Bool = true, screenLocked: Bool = false) {
        active = activeConsoleUser
        locked = screenLocked
        (events, continuation) = AsyncStream.makeStream(of: EnvironmentEvent.self)
    }

    public var isActiveConsoleUser: Bool { lock.withLock { active } }
    public var isScreenLocked: Bool { lock.withLock { locked } }

    /// Changes the state and emits the matching event.
    public func send(_ event: EnvironmentEvent) {
        lock.withLock {
            switch event {
            case .screenLocked: locked = true
            case .screenUnlocked: locked = false
            case .userSwitchedOut: active = false
            case .userSwitchedIn: active = true
            case .willSleep, .didWake: break
            }
        }
        continuation.yield(event)
    }
}

/// A subscription's first answer and its events (docs 4.3 "request + events").
/// Create `events` with `.bufferingNewest(1)` and put the full current state
/// in every event: a slow client then gets the newest value, not a backlog
/// (docs 4.8, event lane).
public struct OperationStream: Sendable {
    public let first: any BridgeBody
    public let events: AsyncStream<any BridgeBody>

    public init(first: any BridgeBody, events: AsyncStream<any BridgeBody>) {
        self.first = first
        self.events = events
    }
}

/// A handler whose operations stream events (metrics.subscribe, state.subscribe).
/// The stream ends when the companion cancels or the session closes: the
/// handler sees `events` terminated (use `onTermination` to stop work).
public protocol StreamingOperationHandler: OperationHandler {
    func subscribe(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> OperationStream
}

/// Runs an operation on behalf of someone who isn't a connected device
/// (an automation, docs 6.8), through the same pipeline as a request.
public protocol OperationInvoker: Sendable {
    /// The permission an operation needs; `.none` when it needs none, nil when unknown.
    func permission(for op: OperationID) async -> PermissionID??
    func invoke(_ op: OperationID, params: [String: ParamValue], principal: Principal, grants: Set<PermissionID>) async -> WireError?
}
