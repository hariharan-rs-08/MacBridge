import BridgeProtocol
import CompanionSession
import Foundation
import Observation

/// The Mac's automations and alerts on the companion (FR-10, FR-11 6a):
/// followed live, run by hand, enabled/disabled when this device owns them.
@MainActor
@Observable
public final class AutomationsModel {
    public private(set) var automations: [Automation] = []
    public private(set) var runs: [AutomationRun] = []
    public private(set) var alerts: [AlertRecord] = []
    public private(set) var lastResult: String?
    /// Called for each alert that arrives while the app runs (local notification).
    public var onNewAlert: ((AlertRecord) -> Void)?

    private var session: CompanionSession?
    private var deviceID: UUID?
    private var tasks: [Task<Void, Never>] = []
    private var seenAlerts = Set<UUID>()

    public init() {}

    public func connected(to session: CompanionSession, deviceID: UUID) {
        guard self.session !== session else { return }
        self.session = session
        self.deviceID = deviceID
        Log.automations.info("Following automations, history and alerts")
        tasks.forEach { $0.cancel() }
        tasks = [
            Task { [weak self] in
                for await message in await session.subscribe(.automationsList, Empty()) {
                    guard !Task.isCancelled else { return }      // another Mac's now
                    if let list = message.body(as: AutomationList.self) { self?.automations = list.automations }
                }
            },
            Task { [weak self] in
                for await message in await session.subscribe(.automationsHistory, Empty()) {
                    guard !Task.isCancelled else { return }
                    if let history = message.body(as: AutomationHistory.self) { self?.runs = history.runs }
                }
            },
            Task { [weak self] in
                var first = true
                for await message in await session.subscribe(.notificationsHistory, Empty()) {
                    guard !Task.isCancelled else { return }
                    guard let history = message.body(as: NotificationHistory.self) else { continue }
                    self?.received(history.alerts, announce: !first)
                    first = false
                }
            },
        ]
    }

    public func reset() {
        tasks.forEach { $0.cancel() }
        tasks = []
        session = nil
        automations = []
        runs = []
        alerts = []
        seenAlerts = []
    }

    func received(_ list: [AlertRecord], announce: Bool) {
        let new = list.filter { !seenAlerts.contains($0.id) }
        if announce, !new.isEmpty { Log.automations.info("\(new.count, privacy: .public) new alert(s)") }
        seenAlerts.formUnion(list.map(\.id))
        alerts = list
        if announce { new.reversed().forEach { onNewAlert?($0) } }
    }

    /// Whether this device may switch the automation on or off (its owner).
    public func owns(_ automation: Automation) -> Bool { automation.owner == deviceID?.uuidString }

    public func run(_ automation: Automation) async {
        guard let session else { return }
        do throws(CompanionSession.RequestError) {
            let run = try await session.request(.automationsRun, AutomationRef(id: automation.id), as: AutomationRun.self)
            Log.automations.info("Automation \(automation.id, privacy: .public) run: \(run.outcome, privacy: .public)")
            lastResult = run.outcome == "succeeded" ? "“\(automation.name)” ran." : "“\(automation.name)”: \(run.detail ?? run.outcome)"
        } catch {
            Log.automations.error("Automation \(automation.id, privacy: .public) run failed: \(String(describing: error), privacy: .public)")
            if case let .refused(wire) = error { lastResult = wire.message } else { lastResult = "The Mac didn't answer." }
        }
    }

    /// New Automation: the Mac's examples. Nil when the Mac didn't answer
    /// (an older Mac without templates also lands here).
    public func templates() async -> [AutomationTemplate]? {
        guard let session else { return nil }
        do throws(CompanionSession.RequestError) {
            let list = try await session.request(.automationTemplates, Empty(), as: AutomationTemplateList.self)
            Log.automations.info("\(list.templates.count, privacy: .public) automation template(s)")
            return list.templates
        } catch {
            Log.automations.error("Automation templates failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Creates an automation from an example; this device owns it. Returns a
    /// sentence for the user when it fails.
    public func create(from template: AutomationTemplate) async -> String? {
        guard let session else { return String(localized: "Connect to the Mac to add automations.", bundle: .module) }
        do throws(CompanionSession.RequestError) {
            let created = try await session.request(.automationCreateFromTemplate, CreateFromTemplate(templateID: template.id),
                                                    as: AutomationCreated.self)
            Log.automations.info("Automation \(created.id, privacy: .public) created from template \(template.id, privacy: .public)")
            return nil
        } catch {
            Log.automations.error("Create from template \(template.id, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            if case let .refused(wire) = error { return wire.message }
            return String(localized: "The Mac didn’t answer.", bundle: .module)
        }
    }

    public func setEnabled(_ automation: Automation, _ enabled: Bool) async {
        guard let session else { return }
        do throws(CompanionSession.RequestError) {
            _ = try await session.request(.automationsSetEnabled, AutomationRef(id: automation.id, enabled: enabled), as: Empty.self)
            Log.automations.info("Automation \(automation.id, privacy: .public) \(enabled ? "enabled" : "disabled", privacy: .public)")
        } catch {
            Log.automations.error("Automation \(automation.id, privacy: .public) enable/disable failed: \(String(describing: error), privacy: .public)")
        }
    }
}
