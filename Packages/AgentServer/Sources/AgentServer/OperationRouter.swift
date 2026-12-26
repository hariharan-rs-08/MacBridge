import AgentRuntime
import BridgeCore
import BridgeProtocol
import Foundation

/// Runs authenticated requests through the pipeline of docs 4.7 (steps 5–12):
/// authorization, locked-screen policy, confirmation, rate limits,
/// idempotency, deadline, the handler, and the audit layer.
public actor OperationRouter {
    public struct Limits: Sendable {
        public var reads = RateLimit(60, per: 10)
        public var commands = RateLimit(20, per: 10)
        public var idempotencyLifetime: TimeInterval = 600
        public var idempotencyEntriesPerDevice = 1000
        public init() {}
    }

    private var handlers: [OperationID: any OperationHandler] = [:]
    private var policies: [OperationID: OperationPolicy] = [:]
    /// Mac setting per operation, overriding the policy's `allowedWhileLocked`.
    private var lockedOverrides: [OperationID: Bool] = [:]
    private let registry: OperationRegistry
    private let clock: any BridgeClock
    private let audit: any AuditSink
    private let environment: any SessionEnvironment
    private let limits: Limits
    private var calls: [String: [TimeInterval]] = [:]
    private var idempotency: [UUID: [UUID: (at: TimeInterval, outcome: Outcome)]] = [:]

    public enum Outcome: Sendable {
        case body(any BridgeBody)
        case error(WireError)
        case stream(OperationStream)
    }

    public init(registry: OperationRegistry, clock: any BridgeClock, audit: any AuditSink,
                environment: any SessionEnvironment, limits: Limits = Limits()) {
        self.registry = registry
        self.clock = clock
        self.audit = audit
        self.environment = environment
        self.limits = limits
    }

    /// Registers a feature handler. Every operation must be in the wire
    /// registry and handled once.
    public func register(_ handler: any OperationHandler) {
        for policy in handler.policies {
            precondition(registry[policy.op] != nil, "\(policy.op) is not in the operation registry")
            precondition(handlers[policy.op] == nil, "\(policy.op) registered twice")
            handlers[policy.op] = handler
            policies[policy.op] = policy
        }
        Log.rpc.debug("Registered handler for [\(handler.policies.map(\.op.rawValue).joined(separator: ", "), privacy: .public)]")
    }

    public func setAllowedWhileLocked(_ allowed: Bool, for op: OperationID) {
        Log.rpc.info("\(op.rawValue, privacy: .public) allowed while locked: \(allowed, privacy: .public)")
        lockedOverrides[op] = allowed
    }

    /// The Mac user's "allowed while locked" switch for a permission (2.4):
    /// applies to every registered operation that needs it.
    public func setAllowedWhileLocked(_ allowed: Bool, forPermission permission: PermissionID) {
        Log.rpc.debug("Operations needing \(permission.rawValue, privacy: .public) allowed while locked: \(allowed, privacy: .public)")
        for (op, policy) in policies where policy.permission == permission { lockedOverrides[op] = allowed }
    }

    /// Whether operations needing `permission` run while the Mac is locked now.
    public func allowedWhileLocked(permission: PermissionID) -> Bool? {
        let ops = policies.filter { $0.value.permission == permission }
        guard !ops.isEmpty else { return nil }
        return ops.allSatisfy { lockedOverrides[$0.key] ?? $0.value.allowedWhileLocked }
    }

    /// `command.outcome` (docs 4.7): the stored result of a command sent with
    /// this key by this device to this agent instance.
    public func outcome(deviceID: UUID, idem: UUID) -> CommandOutcome {
        switch storedOutcome(deviceID, idem) {
        case .body?: CommandOutcome(status: "succeeded")
        case let .error(error)?: CommandOutcome(status: "failed", error: error)
        case .stream?, nil: CommandOutcome(status: "unknown")
        }
    }

    public var registeredOperations: [OperationID] { policies.keys.sorted { $0.rawValue < $1.rawValue } }

    /// The capability list for a device (docs 4.1): every registered
    /// operation with what this device may do with it right now.
    public func capabilities(grants: Set<PermissionID>) async -> [CapabilityDescriptor] {
        var list: [CapabilityDescriptor] = []
        for op in registeredOperations {
            guard let policy = policies[op], let handler = handlers[op] else { continue }
            var availability = await handler.availability(of: op)
            if availability == .available, let permission = policy.permission, !grants.contains(permission) {
                availability = .permissionRequired
            }
            list.append(CapabilityDescriptor(id: op, version: policy.version, permission: policy.permission,
                                             availability: availability, apiTier: policy.apiTier,
                                             requiresConfirmation: policy.requiresConfirmation,
                                             allowedWhileLocked: lockedOverrides[op] ?? policy.allowedWhileLocked))
        }
        return list
    }

    public func handles(_ op: OperationID) -> Bool { handlers[op] != nil }

    public func route(_ request: IncomingMessage, deviceID: UUID, grants: Set<PermissionID>, instanceID: UUID) async -> Outcome {
        await route(request, principal: .device(deviceID), grants: grants, instanceID: instanceID)
    }

    /// The pipeline for any principal (devices, automations).
    public func route(_ request: IncomingMessage, principal who: Principal, grants: Set<PermissionID>, instanceID: UUID) async -> Outcome {
        let started = ContinuousClock.now
        let outcome = await pipeline(request, principal: who, grants: grants, instanceID: instanceID)
        let elapsed = started.duration(to: .now)
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        let op = request.header.op?.rawValue ?? "?"
        let caller: String = switch who {
        case let .device(id): "device \(id.uuidString)"
        case let .automation(id, _): "automation \(id.uuidString)"
        case .localUser: "local user"
        }
        switch outcome {
        case .body:
            Log.rpc.debug("\(op, privacy: .public) from \(caller, privacy: .public): ok in \(ms, format: .fixed(precision: 1), privacy: .public) ms")
        case .stream:
            Log.rpc.debug("\(op, privacy: .public) from \(caller, privacy: .public): subscribed in \(ms, format: .fixed(precision: 1), privacy: .public) ms")
        case let .error(error):
            Log.rpc.error("\(op, privacy: .public) from \(caller, privacy: .public) failed: \(error.code.rawValue, privacy: .public) in \(ms, format: .fixed(precision: 1), privacy: .public) ms")
        }
        return outcome
    }

    private func pipeline(_ request: IncomingMessage, principal who: Principal, grants: Set<PermissionID>, instanceID: UUID) async -> Outcome {
        let header = request.header
        guard let op = header.op, let policy = policies[op], let handler = handlers[op] else {
            return .error(WireError(code: .unknownOperation, message: "This Mac doesn't offer that."))
        }
        let principal: String
        let deviceID: UUID
        switch who {
        case let .device(id):
            principal = "device:\(id.uuidString)"
            deviceID = id
        case let .automation(id, _):
            principal = "automation:\(id.uuidString)"
            deviceID = id               // rate limits and idempotency per automation
        case .localUser:
            principal = "local"
            deviceID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        }

        // 5. Authorization and the locked-screen policy.
        if let permission = policy.permission, !grants.contains(permission) {
            return await finish(policy, principal, .error(WireError(code: .permissionNotGranted, message: "This device isn't allowed to do that. Allow it on the Mac.")))
        }
        if !(lockedOverrides[op] ?? policy.allowedWhileLocked), await environment.isScreenLocked {
            return await finish(policy, principal, .error(WireError(code: .macLocked, message: "The Mac is locked.", retryable: true)))
        }
        let availability = await handler.availability(of: op)
        if availability == .osPermissionRequired {
            let permission = await handler.missingOSPermission(for: op)
            Log.server.notice("\(op.rawValue, privacy: .public) refused: macOS \(permission ?? "privacy", privacy: .public) permission missing")
            let message = permission.map {
                "MacBridge needs the \($0) permission on the Mac: System Settings › Privacy & Security › \($0)."
            } ?? "MacBridge needs a macOS permission on the Mac: System Settings › Privacy & Security."
            return await finish(policy, principal, .error(WireError(code: .osPermissionRequired, message: message,
                                                                    details: permission.map { ["permission": $0] })))
        }
        if availability != .available {
            return await finish(policy, principal, .error(WireError(code: .unsupported, message: "Not available on this Mac right now.")))
        }
        // 8. Confirmation from the native sheet.
        if policy.requiresConfirmation, (request.body as? any ConfirmableBody)?.confirmed != true {
            return .error(WireError(code: .confirmationRequired, message: "Confirm this on the device first."))
        }
        // 7. Idempotency: a repeated key gets the stored outcome, never a second run.
        if policy.kind == .command, let idem = header.idem, let stored = storedOutcome(deviceID, idem) {
            return stored
        }
        // 8. Rate limits.
        let general = policy.kind == .read ? limits.reads : limits.commands
        let allowed = policy.continuous
            ? allow("\(deviceID)|\(op)", policy.rateLimit ?? OperationPolicy.continuousLimit)
            : allow("\(deviceID)|\(policy.kind)", general) && (policy.rateLimit.map { allow("\(deviceID)|\(op)", $0) } ?? true)
        guard allowed else {
            Log.server.notice("\(op.rawValue, privacy: .public) from \(deviceID.uuidString, privacy: .public) refused: rate limit")
            return .error(WireError(code: .rateLimited, message: "Too many requests. Try again in a moment.", retryable: true))
        }
        // 9. Execute, within the deadline.
        let deadline = header.deadlineMs.map { clock.now + Double($0) / 1000 }
        let context = RequestContext(principal: who, deviceID: deviceID, grants: grants,
                                     requestID: header.id, instanceID: instanceID, deadline: deadline)
        if registry[op]?.event != nil, let streaming = handler as? any StreamingOperationHandler {
            do throws(WireError) {
                return await finish(policy, principal, .stream(try await streaming.subscribe(request, context: context)))
            } catch {
                return await finish(policy, principal, .error(error))
            }
        }
        let outcome = await run(handler, request, context, timeout: header.deadlineMs.map { Double($0) / 1000 },
                                kind: policy.kind)
        // 10. Remember the outcome under the idempotency key.
        if policy.kind == .command, let idem = header.idem { store(outcome, deviceID, idem) }
        return await finish(policy, principal, outcome)
    }

    // MARK: - Steps

    private func run(_ handler: any OperationHandler, _ request: IncomingMessage, _ context: RequestContext,
                     timeout: TimeInterval?, kind: OperationPolicy.Kind) async -> Outcome {
        let work: @Sendable () async -> Outcome = {
            do throws(WireError) {
                return .body(try await handler.handle(request, context: context))
            } catch {
                return .error(error)
            }
        }
        guard let timeout else { return await work() }
        // Race the handler against the deadline without waiting for a handler
        // that ignores cancellation (a task group would wait for it).
        let clock = self.clock
        let worker = Task { await work() }
        let first: Outcome? = await withCheckedContinuation { continuation in
            let once = Once()
            Task {
                let outcome = await worker.value
                once.run { continuation.resume(returning: outcome) }
            }
            Task {
                try? await clock.sleep(for: timeout)
                once.run { continuation.resume(returning: nil) }
            }
        }
        if let first { return first }
        worker.cancel()
        // A command may still finish on the Mac: its outcome is unknown.
        return .error(kind == .command
            ? WireError(code: .outcomeUnknown, message: "The Mac didn't answer in time; check whether it happened.")
            : WireError(code: .timeout, message: "The Mac didn't answer in time.", retryable: true))
    }

    /// 11. The audit layer: every state-changing operation, redacted.
    private func finish(_ policy: OperationPolicy, _ principal: String, _ outcome: Outcome) async -> Outcome {
        if policy.kind == .command {
            let result: String = switch outcome {
            case .body, .stream: "ok"
            case let .error(error): error.code.rawValue
            }
            await audit.record(AuditEntry(time: Date(), principal: principal, op: policy.op, outcome: result))
        }
        return outcome
    }

    private func allow(_ key: String, _ limit: RateLimit) -> Bool {
        let now = clock.now
        var recent = calls[key, default: []].filter { now - $0 < limit.per }
        guard recent.count < limit.count else {
            calls[key] = recent
            return false
        }
        recent.append(now)
        calls[key] = recent
        return true
    }

    private func storedOutcome(_ device: UUID, _ idem: UUID) -> Outcome? {
        guard let entry = idempotency[device]?[idem], clock.now - entry.at < limits.idempotencyLifetime else { return nil }
        return entry.outcome
    }

    private func store(_ outcome: Outcome, _ device: UUID, _ idem: UUID) {
        let now = clock.now
        var entries = idempotency[device, default: [:]].filter { now - $0.value.at < limits.idempotencyLifetime }
        if entries.count >= limits.idempotencyEntriesPerDevice,
           let oldest = entries.min(by: { $0.value.at < $1.value.at })?.key {
            entries[oldest] = nil
        }
        entries[idem] = (now, outcome)
        idempotency[device] = entries
    }
}

extension OperationRouter: OperationInvoker {
    public func permission(for op: OperationID) -> PermissionID?? {
        guard let policy = policies[op] else { return nil }
        return .some(policy.permission)
    }

    public func invoke(_ op: OperationID, params: [String: ParamValue], principal: Principal, grants: Set<PermissionID>) async -> WireError? {
        let message: IncomingMessage
        do {
            message = try registry.decode(BridgeJSON.encode(Envelope.request(op, ActionParams(params), idem: UUID())))
        } catch {
            Log.rpc.error("Automation step \(op.rawValue, privacy: .public) has settings that don't decode: \(String(describing: error), privacy: .public)")
            return WireError(code: .invalidInput, message: "The step's settings don't fit \(op.rawValue).")
        }
        switch await route(message, principal: principal, grants: grants, instanceID: UUID()) {
        case .body: return nil
        case let .error(error): return error
        case .stream: return WireError(code: .invalidInput, message: "\(op.rawValue) can't be a step.")
        }
    }
}
