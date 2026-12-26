import Foundation

// Phase 6: automation and notifications (FR-10, FR-11, docs 6.8, 6.9).

extension PermissionID {
    public static let automationManage: PermissionID = "automation.manage"

    /// `automation.unattended.<permission>`: an automation may use that
    /// permission with nobody present (docs 6.8).
    public static func unattended(_ permission: PermissionID) -> PermissionID {
        PermissionID(rawValue: "automation.unattended.\(permission.rawValue)")
    }
}

extension OperationID {
    public static let automationsList: OperationID = "automations.list"
    public static let automationsSave: OperationID = "automations.save"
    public static let automationsDelete: OperationID = "automations.delete"
    public static let automationsSetEnabled: OperationID = "automations.setEnabled"
    public static let automationsRun: OperationID = "automations.run"
    public static let automationsHistory: OperationID = "automations.history"
    public static let notificationsHistory: OperationID = "notifications.history"
    public static let notificationsPreferences: OperationID = "notifications.preferences"
    /// A step that raises an alert (Mac notification + companion history).
    public static let notificationsPost: OperationID = "notifications.post"
    /// New Automation: the examples the Mac can create (read-only).
    public static let automationTemplates: OperationID = "automation.templates"
    /// New Automation: creates one example on the Mac, owned by the device.
    public static let automationCreateFromTemplate: OperationID = "automation.createFromTemplate"
}

/// What starts an automation. Tagged by `type`; unknown types decode to
/// `.unknown` (never run).
public enum AutomationTrigger: Codable, Sendable, Equatable {
    case manual                                       // a button: the "macro" of FR-07
    case schedule(time: String, weekdays: [Int])      // "07:30", 1 = Sunday … 7; empty = every day
    case interval(minutes: Int)                       // every N minutes, 5…1440
    case event(String)                                // "macWoke", "networkChanged"
    case appLaunched(bundleID: String)
    case metricAbove(metric: String, value: Double)   // checked every 30 s, fires on crossing
    case webhook(hookID: UUID)
    case unknown(String)

    private enum Keys: String, CodingKey { case type, time, weekdays, minutes, event, bundleID, metric, value, hookID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "manual": self = .manual
        case "schedule": self = .schedule(time: try c.decode(String.self, forKey: .time), weekdays: try c.decodeIfPresent([Int].self, forKey: .weekdays) ?? [])
        case "interval": self = .interval(minutes: try c.decode(Int.self, forKey: .minutes))
        case "event": self = .event(try c.decode(String.self, forKey: .event))
        case "appLaunched": self = .appLaunched(bundleID: try c.decode(String.self, forKey: .bundleID))
        case "metricAbove": self = .metricAbove(metric: try c.decode(String.self, forKey: .metric), value: try c.decode(Double.self, forKey: .value))
        case "webhook": self = .webhook(hookID: try c.decode(UUID.self, forKey: .hookID))
        default: self = .unknown(type)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .manual: try c.encode("manual", forKey: .type)
        case let .schedule(time, weekdays):
            try c.encode("schedule", forKey: .type); try c.encode(time, forKey: .time); try c.encode(weekdays, forKey: .weekdays)
        case let .interval(minutes): try c.encode("interval", forKey: .type); try c.encode(minutes, forKey: .minutes)
        case let .event(event): try c.encode("event", forKey: .type); try c.encode(event, forKey: .event)
        case let .appLaunched(bundleID): try c.encode("appLaunched", forKey: .type); try c.encode(bundleID, forKey: .bundleID)
        case let .metricAbove(metric, value):
            try c.encode("metricAbove", forKey: .type); try c.encode(metric, forKey: .metric); try c.encode(value, forKey: .value)
        case let .webhook(hookID): try c.encode("webhook", forKey: .type); try c.encode(hookID, forKey: .hookID)
        case let .unknown(type): try c.encode(type, forKey: .type)
        }
    }

    /// Nobody is present when it fires: steps need unattended grants (6.8).
    public var isUnattended: Bool { self != .manual }
}

/// Must hold when the trigger fires, or the run is skipped.
public enum AutomationCondition: Codable, Sendable, Equatable {
    case metricBelow(metric: String, value: Double)
    case metricAbove(metric: String, value: Double)
    case timeBetween(from: String, to: String)        // "22:00"…"06:00" wraps midnight
    case appRunning(bundleID: String)
    case unknown(String)

    private enum Keys: String, CodingKey { case type, metric, value, from, to, bundleID }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "metricBelow": self = .metricBelow(metric: try c.decode(String.self, forKey: .metric), value: try c.decode(Double.self, forKey: .value))
        case "metricAbove": self = .metricAbove(metric: try c.decode(String.self, forKey: .metric), value: try c.decode(Double.self, forKey: .value))
        case "timeBetween": self = .timeBetween(from: try c.decode(String.self, forKey: .from), to: try c.decode(String.self, forKey: .to))
        case "appRunning": self = .appRunning(bundleID: try c.decode(String.self, forKey: .bundleID))
        default: self = .unknown(type)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .metricBelow(metric, value):
            try c.encode("metricBelow", forKey: .type); try c.encode(metric, forKey: .metric); try c.encode(value, forKey: .value)
        case let .metricAbove(metric, value):
            try c.encode("metricAbove", forKey: .type); try c.encode(metric, forKey: .metric); try c.encode(value, forKey: .value)
        case let .timeBetween(from, to): try c.encode("timeBetween", forKey: .type); try c.encode(from, forKey: .from); try c.encode(to, forKey: .to)
        case let .appRunning(bundleID): try c.encode("appRunning", forKey: .type); try c.encode(bundleID, forKey: .bundleID)
        case let .unknown(type): try c.encode(type, forKey: .type)
        }
    }
}

/// One operation the automation runs, with literal parameters.
public struct AutomationStep: Codable, Sendable, Equatable {
    public var op: OperationID
    public var params: [String: ParamValue]
    public init(op: OperationID, params: [String: ParamValue] = [:]) {
        self.op = op
        self.params = params
    }
}

public struct Automation: BridgeBody, Identifiable {
    public var id: UUID
    public var revision: Int
    public var name: String
    public var enabled: Bool
    /// "local" (the Mac user) or a device ID (docs 6.8).
    public var owner: String
    public var trigger: AutomationTrigger
    public var conditions: [AutomationCondition]
    public var steps: [AutomationStep]
    /// Set by the agent when the owner was removed or a step lost its grant.
    public var disabledReason: String?

    public init(id: UUID = UUID(), revision: Int = 0, name: String, enabled: Bool = true, owner: String,
                trigger: AutomationTrigger, conditions: [AutomationCondition] = [], steps: [AutomationStep], disabledReason: String? = nil) {
        self.id = id
        self.revision = revision
        self.name = name
        self.enabled = enabled
        self.owner = owner
        self.trigger = trigger
        self.conditions = conditions
        self.steps = steps
        self.disabledReason = disabledReason
    }

    public static let localOwner = "local"
    public static let maxSteps = 20
    public static let maxSeconds: TimeInterval = 300
}

public struct AutomationList: BridgeBody {
    public var automations: [Automation]
    public init(automations: [Automation]) { self.automations = automations }
}

public struct AutomationRef: BridgeBody {
    public var id: UUID
    public var revision: Int?
    public var enabled: Bool?
    public init(id: UUID, revision: Int? = nil, enabled: Bool? = nil) {
        self.id = id
        self.revision = revision
        self.enabled = enabled
    }
}

public struct AutomationSaved: BridgeBody {
    public var revision: Int
    public init(revision: Int) { self.revision = revision }
}

public struct AutomationRun: BridgeBody, Identifiable {
    public var id: UUID
    public var automationID: UUID
    public var name: String
    public var trigger: String
    public var started: Date
    public var finished: Date?
    /// "succeeded", "failed", "skipped" (conditions), "refused" (authorization), "cancelled".
    public var outcome: String
    public var detail: String?

    public init(id: UUID = UUID(), automationID: UUID, name: String, trigger: String, started: Date, finished: Date? = nil,
                outcome: String, detail: String? = nil) {
        self.id = id
        self.automationID = automationID
        self.name = name
        self.trigger = trigger
        self.started = started
        self.finished = finished
        self.outcome = outcome
        self.detail = detail
    }
}

public struct AutomationHistory: BridgeBody {
    public var runs: [AutomationRun]
    public init(runs: [AutomationRun]) { self.runs = runs }
}

// MARK: - New Automation (templates)

/// An example a device can start from ("Start from an example. You can
/// change it later."). The Mac decides what each one does; the device only
/// shows the list and picks one.
public struct AutomationTemplate: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// When it runs, in a few words ("Every day at 21:00").
    public var summary: String
    /// SF Symbol.
    public var symbol: String
    /// True when a trigger starts it (a switch in the list); false for one
    /// run by hand (a Run button).
    public var isAutomatic: Bool

    public init(id: String, name: String, summary: String, symbol: String, isAutomatic: Bool) {
        self.id = id
        self.name = name
        self.summary = summary
        self.symbol = symbol
        self.isAutomatic = isAutomatic
    }
}

/// `automation.templates`.
public struct AutomationTemplateList: BridgeBody {
    public var templates: [AutomationTemplate]
    public init(templates: [AutomationTemplate]) { self.templates = templates }
}

/// `automation.createFromTemplate`.
public struct CreateFromTemplate: BridgeBody {
    public var templateID: String
    public init(templateID: String) { self.templateID = templateID }
}

/// The automation a template created (it also arrives on `automations.list`).
public struct AutomationCreated: BridgeBody {
    public var id: UUID
    public var revision: Int
    public init(id: UUID, revision: Int) {
        self.id = id
        self.revision = revision
    }
}

// MARK: - Notifications (6a)

public struct AlertRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var time: Date
    /// "alert" (a notifications.post step), "automationFailed", "device".
    public var kind: String
    public var title: String
    public var body: String?

    public init(id: UUID = UUID(), time: Date, kind: String, title: String, body: String? = nil) {
        self.id = id
        self.time = time
        self.kind = kind
        self.title = title
        self.body = body
    }
}

public struct NotificationHistory: BridgeBody {
    public var alerts: [AlertRecord]
    public init(alerts: [AlertRecord]) { self.alerts = alerts }
}

public struct NotificationPreferences: BridgeBody {
    public var alerts: Bool
    public var automationFailures: Bool
    public var onMac: Bool
    public var onDevices: Bool

    public init(alerts: Bool = true, automationFailures: Bool = true, onMac: Bool = true, onDevices: Bool = true) {
        self.alerts = alerts
        self.automationFailures = automationFailures
        self.onMac = onMac
        self.onDevices = onDevices
    }
}

/// `notifications.post` step: a title (and optional body) only; payloads
/// stay out of notifications by default (FR-11).
public struct PostAlert: BridgeBody {
    public var title: String
    public var body: String?
    public init(title: String, body: String? = nil) {
        self.title = title
        self.body = body
    }
}
