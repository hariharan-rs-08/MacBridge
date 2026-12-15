import BridgeProtocol
import CompanionHost
import SwiftUI
import UserNotifications

/// The Mac's automations (FR-10): run by hand, see what ran.
struct AutomationsScreen: View {
    let model: AutomationsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let result = model.lastResult {
                    Section { Text(result).font(.callout) }
                }
                Section("Automations") {
                    if model.automations.isEmpty {
                        Text("None yet. Create them in MacBridge on the Mac (menu › Automations).").foregroundStyle(.secondary)
                    }
                    ForEach(model.automations) { automation in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(automation.name)
                                Text(automation.enabled ? summary(automation) : (automation.disabledReason ?? "Off"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if automation.trigger == .manual && automation.enabled {
                                Button("Run") { Task { await model.run(automation) } }.buttonStyle(.bordered)
                            }
                            if model.owns(automation) {
                                Toggle("On", isOn: Binding(get: { automation.enabled },
                                                           set: { on in Task { await model.setEnabled(automation, on) } }))
                                    .labelsHidden()
                            }
                        }
                    }
                }
                Section("Recent runs") {
                    ForEach(model.runs.prefix(30)) { run in
                        VStack(alignment: .leading) {
                            Text("\(run.name) · \(run.outcome)")
                            Text("\(run.started.formatted(date: .abbreviated, time: .shortened))\(run.detail.map { " · \($0)" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Automations")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func summary(_ automation: Automation) -> String {
        switch automation.trigger {
        case .manual: "Run by hand"
        case let .schedule(time, _): "Every day at \(time)"
        case let .interval(minutes): "Every \(minutes) min"
        case .event("macWoke"): "When the Mac wakes"
        case .event: "On a Mac event"
        case .appLaunched: "When an app opens"
        case .metricAbove: "When a value is high"
        case .webhook: "Webhook"
        case .unknown: "Needs a newer app"
        }
    }
}

/// FR-11 6a: the Mac's alerts.
struct AlertsScreen: View {
    let model: AutomationsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(model.alerts) { alert in
                VStack(alignment: .leading) {
                    Text(alert.title).font(.headline)
                    if let body = alert.body { Text(body) }
                    Text(alert.time.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }
            }
            .overlay { if model.alerts.isEmpty { ContentUnavailableView("No alerts", systemImage: "bell.slash") } }
            .navigationTitle("Alerts")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Local notifications for alerts while the app runs (FR-11 6a).
enum LocalAlerts {
    static func show(_ alert: AlertRecord) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else {
                Log.ui.info("Alert \(alert.id, privacy: .public) not shown: notifications not allowed")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            if let body = alert.body { content.body = body }
            center.add(UNNotificationRequest(identifier: alert.id.uuidString, content: content, trigger: nil)) { error in
                if let error { Log.ui.error("Alert notification failed: \(String(describing: error), privacy: .public)") }
            }
        }
    }
}
