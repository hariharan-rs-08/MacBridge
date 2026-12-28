import AgentRuntime
import BridgeCore
import BridgeProtocol
import Foundation

/// Where automations, runs and alerts are kept (the Mac app backs it with
/// signed files in AgentStore).
public protocol AutomationStorage: Sendable {
    func loadAutomations() -> [Automation]
    func saveAutomations(_ automations: [Automation])
    func loadPreferences() -> NotificationPreferences
    func savePreferences(_ preferences: NotificationPreferences)
}

public final class InMemoryAutomationStorage: AutomationStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var automations: [Automation] = []
    private var preferences = NotificationPreferences()
    public init() {}
    public func loadAutomations() -> [Automation] { lock.withLock { automations } }
    public func saveAutomations(_ automations: [Automation]) { lock.withLock { self.automations = automations } }
    public func loadPreferences() -> NotificationPreferences { lock.withLock { preferences } }
    public func savePreferences(_ preferences: NotificationPreferences) { lock.withLock { self.preferences = preferences } }
}

/// Automations (FR-10, docs 6.8) and alerts (FR-11 6a).
///
/// Every step runs through the router as `automation(id, owner)`. Steps of
/// an unattended run need the owner's **current** grant and its
/// `automation.unattended.<permission>` grant; a manual run by a device is
/// authorized with that device's own grants (it is present). 20 steps,
/// 5 minutes, and no step can start another automation.
public actor AutomationEngine: StreamingOperationHandler {
    public struct Hooks: Sendable {
        /// Current grants of an owner ("local" or a device ID); nil when the owner is gone or revoked.
        public var grants: @Sendable (String) async -> Set<PermissionID>?
        /// The newest value of a metric (triggers and conditions).
        public var metric: @Sendable (String) async -> Double?
        public var appRunning: @Sendable (String) -> Bool
        /// A new alert to show on the Mac (UserNotifications in the app).
        public var alert: @Sendable (AlertRecord) -> Void
        public var audit: (any AuditSink)?

        public init(grants: @escaping @Sendable (String) async -> Set<PermissionID>?, metric: @escaping @Sendable (String) async -> Double? = { _ in nil },
                    appRunning: @escaping @Sendable (String) -> Bool = { _ in false }, alert: @escaping @Sendable (AlertRecord) -> Void = { _ in },
                    audit: (any AuditSink)? = nil) {
            self.grants = grants
            self.metric = metric
            self.appRunning = appRunning
            self.alert = alert
            self.audit = audit
        }
    }

    private let storage: any AutomationStorage
    private let hooks: Hooks
    private let clock: any BridgeClock
    private var invoker: (any OperationInvoker)?
    private var automations: [Automation]
    private var preferences: NotificationPreferences
    private var runs: [AutomationRun] = []
    private var alerts: [AlertRecord] = []
    private var running: [UUID: Task<Void, Never>] = [:]
    private var listSubscribers: [UUID: AsyncStream<any BridgeBody>.Continuation] = [:]
    private var historySubscribers: [UUID: AsyncStream<any BridgeBody>.Continuation] = [:]
    private var alertSubscribers: [UUID: AsyncStream<any BridgeBody>.Continuation] = [:]
    private var scheduler: Task<Void, Never>?
    private var lastFired: [UUID: Date] = [:]
    private var metricWasAbove: [UUID: Bool] = [:]

    /// Operations a step may never use (no loops, no settings changes).
    static let forbiddenSteps: Set<OperationID> = [
        .automationsRun, .automationsSave, .automationsDelete, .automationsSetEnabled, .automationsList, .automationsHistory,
        .notificationsPreferences, .notificationsHistory, .grantsRequest, .dashboardsSave, .dashboardsDelete, .deviceForget,
        .stateSubscribe, .metricsSubscribe, .automationTemplates, .automationCreateFromTemplate,
    ]
    public static let maxHistory = 200

    public init(storage: any AutomationStorage, hooks: Hooks, clock: any BridgeClock = SystemClock()) {
        self.storage = storage
        self.hooks = hooks
        self.clock = clock
        automations = storage.loadAutomations()
        preferences = storage.loadPreferences()
        let total = automations.count, enabled = automations.filter(\.enabled).count
        Log.automation.info("Loaded \(total, privacy: .public) automations (\(enabled, privacy: .public) enabled)")
    }

    /// The router that runs steps; set by the Mac app after registering.
    public func attach(_ invoker: any OperationInvoker) {
        self.invoker = invoker
        Log.automation.info("Automation engine attached to the router")
    }

    public nonisolated var policies: [OperationPolicy] {
        [
            OperationPolicy(.automationsList, kind: .read, permission: nil),
            OperationPolicy(.automationsHistory, kind: .read, permission: nil),
            OperationPolicy(.automationsSave, kind: .command, permission: .automationManage),
            OperationPolicy(.automationsDelete, kind: .command, permission: .automationManage),
            OperationPolicy(.automationsSetEnabled, kind: .command, permission: .automationManage),
            OperationPolicy(.automationsRun, kind: .command, permission: nil, rateLimit: RateLimit(10, per: 60)),
            OperationPolicy(.automationTemplates, kind: .read, permission: nil),
            OperationPolicy(.automationCreateFromTemplate, kind: .command, permission: .automationManage, rateLimit: RateLimit(10, per: 60)),
            OperationPolicy(.notificationsHistory, kind: .read, permission: nil),
            OperationPolicy(.notificationsPreferences, kind: .command, permission: .automationManage),
            OperationPolicy(.notificationsPost, kind: .command, permission: .automationManage),
        ]
    }

    // MARK: - Requests

    public func subscribe(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> OperationStream {
        let id = UUID()
        let (events, continuation) = AsyncStream.makeStream(of: (any BridgeBody).self, bufferingPolicy: .bufferingNewest(1))
        let first: any BridgeBody
        switch request.header.op {
        case .automationsList?:
            listSubscribers[id] = continuation
            first = AutomationList(automations: automations)
        case .automationsHistory?:
            historySubscribers[id] = continuation
            first = AutomationHistory(runs: runs)
        default:
            alertSubscribers[id] = continuation
            first = NotificationHistory(alerts: alerts)
        }
        Log.automation.info("Subscriber \(id.uuidString, privacy: .public) added to \(request.header.op?.rawValue ?? "notifications", privacy: .public)")
        continuation.onTermination = { _ in Task { await self.unsubscribe(id) } }
        return OperationStream(first: first, events: events)
    }

    public func handle(_ request: IncomingMessage, context: RequestContext) async throws(WireError) -> any BridgeBody {
        let op = request.header.op?.rawValue ?? "none"
        guard case let .device(device) = context.principal else {
            Log.automation.notice("\(op, privacy: .public) refused: not called by a device")
            throw WireError(code: .permissionNotGranted, message: "Devices only.")
        }
        switch request.header.op {
        case .automationsSave?:
            guard let automation = request.body(as: Automation.self) else {
                Log.automation.info("automations.save rejected: body isn't an automation")
                throw WireError(code: .invalidInput, message: "Not an automation.")
            }
            return AutomationSaved(revision: try await save(automation, by: device.uuidString))
        case .automationsDelete?:
            guard let ref = request.body(as: AutomationRef.self) else {
                Log.automation.info("automations.delete rejected: no automation reference")
                throw WireError(code: .invalidInput, message: "Unknown automation.")
            }
            try delete(ref.id, by: device.uuidString)
            return Empty()
        case .automationsSetEnabled?:
            guard let ref = request.body(as: AutomationRef.self), let enabled = ref.enabled else {
                Log.automation.info("automations.setEnabled rejected: no automation reference or state")
                throw WireError(code: .invalidInput, message: "Unknown automation.")
            }
            try setEnabled(ref.id, enabled, by: device.uuidString)
            return Empty()
        case .automationsRun?:
            guard let ref = request.body(as: AutomationRef.self), let automation = automations.first(where: { $0.id == ref.id }),
                  automation.enabled, automation.trigger == .manual else {
                Log.automation.info("automations.run from \(device.uuidString, privacy: .public) rejected: unknown, disabled or not a manual automation")
                throw WireError(code: .invalidInput, message: "That automation can't be run from a device.")
            }
            // The device is present: its own current grants authorize the steps.
            return await execute(automation, trigger: "device", runAs: .device(device), grants: context.grants)
        case .automationTemplates?:
            Log.automation.debug("automation.templates for \(device.uuidString, privacy: .public): \(AutomationTemplates.all.count, privacy: .public) templates")
            return AutomationTemplateList(templates: AutomationTemplates.list)
        case .automationCreateFromTemplate?:
            guard let body = request.body(as: CreateFromTemplate.self), let template = AutomationTemplates.template(body.templateID) else {
                Log.automation.info("automation.createFromTemplate from \(device.uuidString, privacy: .public) rejected: unknown template")
                throw WireError(code: .invalidInput, message: "Unknown example.")
            }
            var automation = template.make()
            automation.id = UUID()
            automation.revision = 0
            // The same path as automations.save: validated, owned by the device.
            let revision = try await save(automation, by: device.uuidString)
            Log.automation.info("Automation \(automation.id.uuidString, privacy: .public) created from template \(body.templateID, privacy: .public) by \(device.uuidString, privacy: .public)")
            return AutomationCreated(id: automation.id, revision: revision)
        case .notificationsPreferences?:
            if let new = request.body(as: NotificationPreferences.self) {
                preferences = new
                storage.savePreferences(new)
                Log.automation.info("Notification preferences changed by \(device.uuidString, privacy: .public)")
            }
            return preferences
        case .notificationsPost?:
            guard let body = request.body(as: PostAlert.self) else {
                Log.automation.info("notifications.post rejected: missing title")
                throw WireError(code: .invalidInput, message: "Missing title.")
            }
            Log.automation.info("Alert posted by \(device.uuidString, privacy: .public)")
            post(AlertRecord(time: Date(), kind: "alert", title: String(body.title.prefix(120)), body: body.body.map { String($0.prefix(240)) }))
            return Empty()
        default:
            Log.automation.error("AutomationEngine got an operation it doesn't handle: \(op, privacy: .public)")
            throw WireError(code: .unknownOperation, message: "Unknown operation.")
        }
    }

    // MARK: - Editing (devices through the router, the Mac app directly)

    public var all: [Automation] { automations }
    public var history: [AutomationRun] { runs }
    public var alertHistory: [AlertRecord] { alerts }

    /// Saves after validation; `editor` is "local" (Mac app) or a device ID.
    @discardableResult
    public func save(_ automation: Automation, by editor: String) async throws(WireError) -> Int {
        var automation = automation
        let id = automation.id.uuidString
        let isNew = !automations.contains(where: { $0.id == automation.id })
        if let existing = automations.first(where: { $0.id == automation.id }) {
            guard existing.owner == editor || editor == Automation.localOwner else {
                Log.automation.notice("Automation \(id, privacy: .public) not saved: \(editor, privacy: .public) isn't its owner")
                throw WireError(code: .permissionNotGranted, message: "Only its owner can change this automation.")
            }
            guard existing.revision == automation.revision else {
                Log.automation.notice("Automation \(id, privacy: .public) not saved: revision conflict (sent \(automation.revision, privacy: .public), stored \(existing.revision, privacy: .public))")
                throw WireError(code: .storeConflict, message: "This automation was changed elsewhere.", details: ["revision": "\(existing.revision)"])
            }
            automation.owner = existing.owner
        } else {
            automation.owner = editor
        }
        if let problem = await problem(with: automation) {
            Log.automation.info("Automation \(id, privacy: .public) not saved: \(problem, privacy: .public)")
            throw WireError(code: .invalidInput, message: problem)
        }
        automation.revision += 1
        automation.disabledReason = nil
        automations.removeAll { $0.id == automation.id }
        automations.append(automation)
        automations.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        persist()
        Log.automation.info("Automation \(id, privacy: .public) \(isNew ? "added" : "edited", privacy: .public) by \(editor, privacy: .public): revision \(automation.revision, privacy: .public), trigger \(Self.kind(of: automation.trigger), privacy: .public), \(automation.steps.count, privacy: .public) steps, \(automation.enabled ? "enabled" : "disabled", privacy: .public)")
        if case let .schedule(time, weekdays) = automation.trigger {
            Log.automation.debug("Automation \(id, privacy: .public) scheduled at \(time, privacy: .public) on \(weekdays.isEmpty ? "every day" : weekdays.map(String.init).joined(separator: ","), privacy: .public)")
        }
        await audit("automations.save", automation, outcome: "ok")
        return automation.revision
    }

    public func delete(_ id: UUID, by editor: String) throws(WireError) {
        guard let existing = automations.first(where: { $0.id == id }) else {
            Log.automation.info("Delete of unknown automation \(id.uuidString, privacy: .public) rejected")
            throw WireError(code: .invalidInput, message: "Unknown automation.")
        }
        guard existing.owner == editor || editor == Automation.localOwner else {
            Log.automation.notice("Automation \(id.uuidString, privacy: .public) not deleted: \(editor, privacy: .public) isn't its owner")
            throw WireError(code: .permissionNotGranted, message: "Only its owner can delete this automation.")
        }
        if running.removeValue(forKey: id)?.cancel() != nil {
            Log.automation.info("Cancelled the running automation \(id.uuidString, privacy: .public) (deleted)")
        }
        automations.removeAll { $0.id == id }
        persist()
        Log.automation.info("Automation \(id.uuidString, privacy: .public) deleted by \(editor, privacy: .public)")
    }

    public func setEnabled(_ id: UUID, _ enabled: Bool, by editor: String) throws(WireError) {
        guard let index = automations.firstIndex(where: { $0.id == id }) else {
            Log.automation.info("Enable/disable of unknown automation \(id.uuidString, privacy: .public) rejected")
            throw WireError(code: .invalidInput, message: "Unknown automation.")
        }
        guard automations[index].owner == editor || editor == Automation.localOwner else {
            Log.automation.notice("Automation \(id.uuidString, privacy: .public) not changed: \(editor, privacy: .public) isn't its owner")
            throw WireError(code: .permissionNotGranted, message: "Only its owner can change this automation.")
        }
        automations[index].enabled = enabled
        automations[index].disabledReason = nil
        if !enabled { running.removeValue(forKey: id)?.cancel() }
        persist()
        Log.automation.info("Automation \(id.uuidString, privacy: .public) \(enabled ? "enabled" : "disabled", privacy: .public) by \(editor, privacy: .public)")
    }

    /// A device was removed or revoked: its automations stop (docs 6.8).
    public func ownerRemoved(_ deviceID: UUID) async {
        var changed = false
        for index in automations.indices where automations[index].owner == deviceID.uuidString && automations[index].enabled {
            automations[index].enabled = false
            automations[index].disabledReason = "Its device was removed from this Mac."
            running.removeValue(forKey: automations[index].id)?.cancel()
            Log.automation.notice("Automation \(self.automations[index].id.uuidString, privacy: .public) disabled: its owner \(deviceID.uuidString, privacy: .public) was removed")
            await audit("automations.disable", automations[index], outcome: "owner removed")
            changed = true
        }
        if changed { persist() }
    }

    public func setPreferences(_ preferences: NotificationPreferences) {
        Log.automation.info("Notification preferences changed on the Mac")
        self.preferences = preferences
        storage.savePreferences(preferences)
    }

    public var currentPreferences: NotificationPreferences { preferences }

    /// Nil if the automation may be saved, else why not (FR-10 "validate before saving").
    func problem(with automation: Automation) async -> String? {
        let name = automation.name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty || name.count > 64 { return "The name must be 1–64 characters." }
        if automation.steps.isEmpty || automation.steps.count > Automation.maxSteps { return "An automation has 1–20 steps." }
        if automation.conditions.count > 5 { return "At most 5 conditions." }
        switch automation.trigger {
        case let .schedule(time, weekdays):
            if Self.minutes(of: time) == nil || !weekdays.allSatisfy({ (1...7).contains($0) }) { return "The schedule time must be HH:MM." }
        case let .interval(minutes):
            if !(5...1440).contains(minutes) { return "Repeat every 5–1440 minutes." }
        case let .event(event):
            if !["macWoke", "networkChanged"].contains(event) { return "Unknown event." }
        case .webhook:
            if automation.owner != Automation.localOwner { return "Webhooks are set up on the Mac." }
        case .unknown:
            return "Unknown trigger."
        case .manual, .appLaunched, .metricAbove:
            break
        }
        for condition in automation.conditions {
            if case .unknown = condition { return "Unknown condition." }
            if case let .timeBetween(from, to) = condition, Self.minutes(of: from) == nil || Self.minutes(of: to) == nil { return "Times must be HH:MM." }
        }
        for step in automation.steps {
            if Self.forbiddenSteps.contains(step.op) { return "\(step.op.rawValue) can't be a step." }
            if step.op != .notificationsPost {
                let needed = await invoker?.permission(for: step.op)
                guard let needed, needed != nil else {
                    return "\(step.op.rawValue) can't be a step: only actions this Mac offers."
                }
            }
            if step.params.count > 10 { return "Too many settings in a step." }
        }
        return nil
    }

    // MARK: - Running

    /// Runs an automation now; returns the record of the run.
    @discardableResult
    func execute(_ automation: Automation, trigger: String, runAs runner: Principal? = nil, grants runnerGrants: Set<PermissionID>? = nil) async -> AutomationRun {
        var run = AutomationRun(automationID: automation.id, name: automation.name, trigger: trigger, started: Date(), outcome: "running")
        let id = automation.id.uuidString
        guard running[automation.id] == nil else {
            Log.automation.info("Automation \(id, privacy: .public) (\(trigger, privacy: .public)) skipped: already running")
            run.outcome = "skipped"
            run.detail = "Already running."
            return record(run)
        }
        if let failed = await failedCondition(automation) {
            Log.automation.info("Automation \(id, privacy: .public) (\(trigger, privacy: .public)) skipped: a condition failed (\(failed))")
            run.outcome = "skipped"
            run.detail = failed
            run.finished = Date()
            return record(run)
        }
        // Who authorizes the steps (docs 6.8).
        let unattended = runner == nil
        let grants: Set<PermissionID>
        if let runnerGrants {
            grants = runnerGrants
        } else if let ownerGrants = await hooks.grants(automation.owner) {
            grants = ownerGrants
        } else if automation.owner == Automation.localOwner {
            // The Mac user can't be unpaired: no grants known means none,
            // not "gone" (steps that need a permission are then refused).
            grants = []
        } else {
            Log.automation.notice("Automation \(id, privacy: .public) (\(trigger, privacy: .public)) refused: its owner is no longer paired")
            run.outcome = "refused"
            run.detail = "Its owner is no longer paired."
            run.finished = Date()
            if let owner = UUID(uuidString: automation.owner) { await ownerRemoved(owner) }
            return record(run)
        }
        let principal = runner ?? .automation(id: automation.id, owner: UUID(uuidString: automation.owner) ?? UUID(uuidString: "00000000-0000-0000-0000-000000000000")!)
        let isLocal = automation.owner == Automation.localOwner

        Log.automation.info("Automation \(id, privacy: .public) run started (trigger \(trigger, privacy: .public), \(automation.steps.count, privacy: .public) steps, \(unattended && !isLocal ? "unattended" : "attended", privacy: .public))")
        let finished = Box()
        let task = Task { [self] in
            let result = await runSteps(automation, principal: principal, grants: grants, unattended: unattended && !isLocal)
            finished.set(result)
        }
        running[automation.id] = task
        let timeout = Task { [clock] in
            try? await clock.sleep(for: Automation.maxSeconds)
            task.cancel()
            if finished.set(("cancelled", "Stopped after 5 minutes.")) {
                Log.automation.notice("Automation \(id, privacy: .public) stopped after \(Automation.maxSeconds, privacy: .public) s")
            }
        }
        let (outcome, detail) = await finished.wait()
        timeout.cancel()
        running[automation.id] = nil
        run.outcome = outcome
        run.detail = detail
        run.finished = Date()
        let seconds = run.finished!.timeIntervalSince(run.started)
        switch outcome {
        case "succeeded":
            Log.automation.info("Automation \(id, privacy: .public) succeeded in \(seconds, format: .fixed(precision: 3), privacy: .public) s")
        case "failed":
            Log.automation.error("Automation \(id, privacy: .public) failed after \(seconds, format: .fixed(precision: 3), privacy: .public) s: \(detail ?? "")")
        default:
            Log.automation.notice("Automation \(id, privacy: .public) ended \(outcome, privacy: .public) after \(seconds, format: .fixed(precision: 3), privacy: .public) s: \(detail ?? "")")
        }
        if outcome != "succeeded", preferences.automationFailures {
            post(AlertRecord(time: Date(), kind: "automationFailed", title: "“\(automation.name)” didn't finish", body: detail))
        }
        await audit("automations.run", automation, outcome: outcome)
        return record(run)
    }

    private func runSteps(_ automation: Automation, principal: Principal, grants: Set<PermissionID>, unattended: Bool) async -> (String, String?) {
        for (index, step) in automation.steps.enumerated() {
            if Task.isCancelled { return ("cancelled", "Stopped.") }
            if step.op == .notificationsPost {
                if case let .string(title)? = step.params["title"] {
                    let body: String? = if case let .string(text)? = step.params["body"] { text } else { nil }
                    post(AlertRecord(time: Date(), kind: "alert", title: String(title.prefix(120)), body: body.map { String($0.prefix(240)) }))
                }
                continue
            }
            guard let invoker, let needed = await invoker.permission(for: step.op) else {
                Log.automation.error("Automation \(automation.id.uuidString, privacy: .public) step \(index + 1, privacy: .public): \(step.op.rawValue, privacy: .public) isn't offered (router \(self.invoker == nil ? "not attached" : "attached", privacy: .public))")
                return ("failed", "Step \(index + 1): \(step.op.rawValue) isn't offered any more.")
            }
            if let permission = needed {
                guard grants.contains(permission) else {
                    Log.automation.notice("Automation \(automation.id.uuidString, privacy: .public) step \(index + 1, privacy: .public) (\(step.op.rawValue, privacy: .public)) refused: permission \(permission.rawValue, privacy: .public) not granted")
                    return ("refused", "Step \(index + 1) needs “\(permission.rawValue)”.")
                }
                if unattended, !grants.contains(.unattended(permission)) {
                    Log.automation.notice("Automation \(automation.id.uuidString, privacy: .public) step \(index + 1, privacy: .public) (\(step.op.rawValue, privacy: .public)) refused: no unattended grant for \(permission.rawValue, privacy: .public)")
                    return ("refused", "Step \(index + 1) needs “\(permission.rawValue)” without anyone present.")
                }
            }
            Log.automation.debug("Automation \(automation.id.uuidString, privacy: .public) step \(index + 1, privacy: .public): \(step.op.rawValue, privacy: .public)")
            if let error = await invoker.invoke(step.op, params: step.params, principal: principal, grants: grants) {
                Log.automation.error("Automation \(automation.id.uuidString, privacy: .public) step \(index + 1, privacy: .public) (\(step.op.rawValue, privacy: .public)) failed: \(error.code.rawValue, privacy: .public) \(error.message, privacy: .public)")
                return ("failed", "Step \(index + 1): \(error.message)")
            }
        }
        return ("succeeded", nil)
    }

    private func failedCondition(_ automation: Automation) async -> String? {
        for condition in automation.conditions {
            switch condition {
            case let .metricBelow(metric, value):
                guard let current = await hooks.metric(metric), current < value else { return "\(metric) wasn't below \(value)." }
            case let .metricAbove(metric, value):
                guard let current = await hooks.metric(metric), current > value else { return "\(metric) wasn't above \(value)." }
            case let .timeBetween(from, to):
                guard let start = Self.minutes(of: from), let end = Self.minutes(of: to) else { return "Bad time." }
                let now = Self.minuteOfDay(Date())
                let inside = start <= end ? (now >= start && now < end) : (now >= start || now < end)
                if !inside { return "Outside \(from)–\(to)." }
            case let .appRunning(bundleID):
                if !hooks.appRunning(bundleID) { return "\(bundleID) wasn't running." }
            case .unknown:
                return "Unknown condition."
            }
        }
        return nil
    }

    private func record(_ run: AutomationRun) -> AutomationRun {
        runs.insert(run, at: 0)
        if runs.count > Self.maxHistory { runs.removeLast(runs.count - Self.maxHistory) }
        for continuation in historySubscribers.values { continuation.yield(AutomationHistory(runs: runs)) }
        return run
    }

    // MARK: - Triggers

    /// Starts the schedule, interval and metric checks (every 30 s).
    public func start() {
        guard scheduler == nil else { return }
        Log.automation.notice("Automation engine started: \(self.automations.count, privacy: .public) automations, \(self.automations.filter(\.enabled).count, privacy: .public) enabled; checking triggers every 30 s")
        let clock = self.clock
        scheduler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick(now: Date())
                try? await clock.sleep(for: 30)
            }
        }
    }

    public func stop() {
        guard let scheduler else { return }
        scheduler.cancel()
        self.scheduler = nil
        Log.automation.notice("Automation engine stopped")
    }

    func tick(now: Date) async {
        for automation in automations where automation.enabled {
            switch automation.trigger {
            case let .schedule(time, weekdays):
                guard let minute = Self.minutes(of: time), Self.minuteOfDay(now) == minute else { continue }
                let weekday = Calendar.current.component(.weekday, from: now)
                guard weekdays.isEmpty || weekdays.contains(weekday) else { continue }
                if let last = lastFired[automation.id], now.timeIntervalSince(last) < 120 { continue }
                lastFired[automation.id] = now
                Log.automation.debug("Automation \(automation.id.uuidString, privacy: .public): schedule \(time, privacy: .public) matched (weekday \(weekday, privacy: .public))")
                fire(automation, trigger: "schedule")
            case let .interval(minutes):
                let last = lastFired[automation.id] ?? .distantPast
                guard now.timeIntervalSince(last) >= Double(minutes) * 60 else { continue }
                lastFired[automation.id] = now
                if last != .distantPast {
                    fire(automation, trigger: "interval")
                } else {
                    Log.automation.debug("Automation \(automation.id.uuidString, privacy: .public): interval of \(minutes, privacy: .public) min starts now")
                }
            case let .metricAbove(metric, value):
                guard let current = await hooks.metric(metric) else { continue }
                let above = current > value
                defer { metricWasAbove[automation.id] = above }
                if above, metricWasAbove[automation.id] == false { fire(automation, trigger: "metric") }
            default:
                continue
            }
        }
    }

    /// A Mac event ("macWoke", "networkChanged").
    public func event(_ name: String) {
        for automation in automations where automation.enabled && automation.trigger == .event(name) { fire(automation, trigger: name) }
    }

    public func appLaunched(_ bundleID: String) {
        for automation in automations where automation.enabled && automation.trigger == .appLaunched(bundleID: bundleID) {
            fire(automation, trigger: "appLaunched")
        }
    }

    /// A verified webhook request (`WebhookListener`).
    public func webhook(_ hookID: UUID) -> Bool {
        guard let automation = automations.first(where: { $0.enabled && $0.trigger == .webhook(hookID: hookID) }) else {
            Log.automation.info("Webhook \(hookID.uuidString) has no enabled automation")
            return false
        }
        fire(automation, trigger: "webhook")
        return true
    }

    /// The Mac user pressed Run in the Mac app.
    @discardableResult
    public func runFromMac(_ id: UUID) async -> AutomationRun? {
        guard let automation = automations.first(where: { $0.id == id }) else {
            Log.automation.info("Run from the Mac of unknown automation \(id.uuidString, privacy: .public) ignored")
            return nil
        }
        return await execute(automation, trigger: "mac", runAs: .localUser, grants: await hooks.grants(Automation.localOwner) ?? [])
    }

    private func fire(_ automation: Automation, trigger: String) {
        Log.automation.info("Automation \(automation.id.uuidString, privacy: .public) triggered (\(trigger, privacy: .public))")
        Task { await self.execute(automation, trigger: trigger) }
    }

    // MARK: - Alerts

    func post(_ alert: AlertRecord) {
        if alert.kind == "alert", !preferences.alerts {
            Log.automation.debug("Alert not shown: alerts are off")
            return
        }
        Log.automation.debug("Alert \(alert.kind, privacy: .public) recorded (on Mac: \(self.preferences.onMac, privacy: .public), on devices: \(self.preferences.onDevices, privacy: .public))")
        alerts.insert(alert, at: 0)
        if alerts.count > Self.maxHistory { alerts.removeLast(alerts.count - Self.maxHistory) }
        if preferences.onMac { hooks.alert(alert) }
        if preferences.onDevices {
            for continuation in alertSubscribers.values { continuation.yield(NotificationHistory(alerts: alerts)) }
        }
    }

    // MARK: - Helpers

    private func persist() {
        storage.saveAutomations(automations)
        for continuation in listSubscribers.values { continuation.yield(AutomationList(automations: automations)) }
    }

    private func unsubscribe(_ id: UUID) {
        Log.automation.info("Subscriber \(id.uuidString, privacy: .public) removed")
        listSubscribers[id] = nil
        historySubscribers[id] = nil
        alertSubscribers[id] = nil
    }

    private func audit(_ op: String, _ automation: Automation, outcome: String) async {
        await hooks.audit?.record(AuditEntry(time: Date(), principal: "automation:\(automation.id.uuidString)", op: OperationID(rawValue: op),
                                             outcome: outcome, detail: automation.name))
    }

    /// The trigger's kind, without its parameters (a webhook's hook ID stays out of the log).
    static func kind(of trigger: AutomationTrigger) -> String {
        switch trigger {
        case .manual: "manual"
        case .schedule: "schedule"
        case .interval: "interval"
        case .event: "event"
        case .appLaunched: "appLaunched"
        case .metricAbove: "metricAbove"
        case .webhook: "webhook"
        case .unknown: "unknown"
        }
    }

    static func minutes(of time: String) -> Int? {
        let parts = time.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    static func minuteOfDay(_ date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: (String, String?)?
        private var waiter: CheckedContinuation<(String, String?), Never>?
        /// True when this call set the value (it came first).
        @discardableResult
        func set(_ new: (String, String?)) -> Bool {
            let (first, continuation): (Bool, CheckedContinuation<(String, String?), Never>?) = lock.withLock {
                guard value == nil else { return (false, nil) }
                value = new
                defer { waiter = nil }
                return (true, waiter)
            }
            continuation?.resume(returning: new)
            return first
        }
        func wait() async -> (String, String?) {
            await withCheckedContinuation { continuation in
                let ready: (String, String?)? = lock.withLock {
                    if let value { return value }
                    waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(returning: ready) }
            }
        }
    }
}

/// Manual automations as buttons (the "macros" of FR-07): the `automations`
/// state topic, for every paired device. Running one is still authorized
/// step by step with the device's own grants.
public final class MacroState: StateProvider, @unchecked Sendable {
    private let engine: AutomationEngine
    public let changes: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    public init(engine: AutomationEngine) {
        self.engine = engine
        (changes, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    }

    public var topics: [String: Set<PermissionID>] { ["automations": [.metricsRead]] }

    public func changed() { continuation.yield() }

    public func values(for topic: String) async -> [String: StateItem] {
        let manual = await engine.all.filter { $0.enabled && $0.trigger == .manual }
        return ["automations.macros": .rows(manual.map { ["id": .string($0.id.uuidString), "label": .string($0.name)] })]
    }
}

public enum AutomationWidgets {
    /// Buttons for the Mac's manual automations.
    public static let macros = WidgetDefinition(
        id: "automations.macros", title: "Macros",
        root: .list(ListNode(bind: .collection("automations.macros"), row: .stack(StackNode(axis: .horizontal, children: [
            .value(ValueNode(bind: .item("label"), format: .number)),
            .button(ButtonNode(label: "Run", symbol: "play.fill",
                               action: ActionRef(op: "automations.run", params: ["id": .string("$item.id")], failureText: "Couldn’t run “{label}”."),
                               role: .standard, progressLabel: "Running…")),
        ])), limit: 20, emptyText: "Create automations with “Run by hand” in MacBridge on the Mac.")),
        summary: "Run your automations by hand", symbol: "play.square.stack", sizes: [.small, .medium])
}
