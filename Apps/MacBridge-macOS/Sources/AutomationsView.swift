import AgentAutomation
import AgentCapabilities
import AppKit
import BridgeDesign
import BridgeProtocol
import SwiftUI

/// FR-10/FR-11 on the Mac: automations, their history, alerts and webhooks.
struct AutomationsView: View {
    let engine: AutomationEngine
    let webhooks: WebhookStore
    let controls: ControlSettingsStore
    @State private var automations: [Automation] = []
    @State private var runs: [AutomationRun] = []
    @State private var preferences = NotificationPreferences()
    @State private var editing: Automation?
    @State private var problem: String?
    @State private var shownSecret: (UUID, Data)?

    var body: some View {
        TabView {
            list.tabItem { Label("Automations", systemImage: "gearshape.2") }
            history.tabItem { Label("History", systemImage: "clock") }
            notifications.tabItem { Label("Notifications", systemImage: "bell") }
        }
        .frame(width: 680, height: 480)
        .task { await reload() }
        .sheet(item: $editing) { automation in
            AutomationEditor(automation: automation, controls: controls) { saved in
                Task {
                    do {
                        try await engine.save(saved, by: Automation.localOwner)
                        if case .webhook = saved.trigger, !webhooks.settings.hooks.contains(where: { $0.automationID == saved.id }) {
                            // The editor made a placeholder hook ID; create the real one.
                            let (entry, secret) = webhooks.create(for: saved.id)
                            var linked = saved
                            linked.trigger = .webhook(hookID: entry.id)
                            linked.revision += 1
                            do {
                                try await engine.save(linked, by: Automation.localOwner)
                            } catch {
                                Log.ui.error("Couldn't link the new webhook to automation \(saved.id.uuidString, privacy: .public): \(String(describing: error), privacy: .public)")
                            }
                            shownSecret = (entry.id, secret)
                        }
                        editing = nil
                        await reload()
                    } catch let error as WireError {
                        Log.ui.error("Saving automation \(saved.id.uuidString, privacy: .public) failed: \(error.message, privacy: .public)")
                        problem = error.message
                    } catch {
                        Log.ui.error("Saving automation \(saved.id.uuidString, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                        problem = "\(error)"
                    }
                }
            } cancel: { editing = nil }
        }
        .alert("Couldn't save", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
        .sheet(isPresented: Binding(get: { shownSecret != nil }, set: { if !$0 { shownSecret = nil } })) {
            if let (id, secret) = shownSecret { WebhookSecretView(hookID: id, secret: secret, port: webhooks.settings.port) { shownSecret = nil } }
        }
    }

    private var list: some View {
        VStack(alignment: .leading) {
            List(automations) { automation in
                HStack {
                    Toggle("", isOn: Binding(get: { automation.enabled }, set: { on in
                        Task {
                            do {
                                try await engine.setEnabled(automation.id, on, by: Automation.localOwner)
                            } catch {
                                Log.ui.error("Couldn't \(on ? "enable" : "disable", privacy: .public) automation \(automation.id.uuidString, privacy: .public): \(String(describing: error), privacy: .public)")
                            }
                            await reload()
                        }
                    })).labelsHidden()
                    VStack(alignment: .leading) {
                        Text(automation.name).font(.headline)
                        Text(describe(automation)).font(.caption).foregroundStyle(.secondary)
                        if let reason = automation.disabledReason { Text(reason).font(.caption).foregroundStyle(Theme.warning) }
                    }
                    Spacer()
                    Button("Run") {
                        Log.ui.info("Run automation \(automation.id.uuidString, privacy: .public) from the Mac")
                        Task { _ = await engine.runFromMac(automation.id); await reload() }
                    }
                    Button("Edit") { editing = automation }
                    Button("Delete", role: .destructive) {
                        Task {
                            do {
                                try await engine.delete(automation.id, by: Automation.localOwner)
                            } catch {
                                Log.ui.error("Couldn't delete automation \(automation.id.uuidString, privacy: .public): \(String(describing: error), privacy: .public)")
                            }
                            for hook in webhooks.settings.hooks where hook.automationID == automation.id { webhooks.remove(hook.id) }
                            await reload()
                        }
                    }
                }
            }
            HStack {
                Button("New Automation…") {
                    editing = Automation(name: "New automation", owner: Automation.localOwner, trigger: .manual,
                                         steps: [AutomationStep(op: .notificationsPost, params: ["title": .string("Hello from MacBridge")])])
                }
                Spacer()
                Toggle("Webhooks (127.0.0.1:\(String(webhooks.settings.port)))", isOn: Binding(get: { webhooks.settings.enabled },
                                                                                             set: { webhooks.setEnabled($0) }))
            }
            .padding(.horizontal)
            .padding(.bottom, Theme.Spacing.related)
        }
    }

    private var history: some View {
        Table(runs) {
            TableColumn("Started") { Text($0.started.formatted(date: .abbreviated, time: .standard)) }.width(150)
            TableColumn("Automation") { Text($0.name) }
            TableColumn("Trigger") { Text($0.trigger) }.width(90)
            TableColumn("Outcome") { Text($0.outcome) }.width(90)
            TableColumn("Detail") { Text($0.detail ?? "") }
        }
    }

    private var notifications: some View {
        Form {
            Toggle("Alerts from automations", isOn: binding(\.alerts))
            Toggle("When an automation fails", isOn: binding(\.automationFailures))
            Toggle("Show on this Mac", isOn: binding(\.onMac))
            Toggle("Send to connected devices", isOn: binding(\.onDevices))
            Text("Notifications show a title only unless an alert step adds text.").font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private func binding(_ key: WritableKeyPath<NotificationPreferences, Bool>) -> Binding<Bool> {
        Binding(get: { preferences[keyPath: key] }, set: { value in
            preferences[keyPath: key] = value
            Task { await engine.setPreferences(preferences) }
        })
    }

    private func reload() async {
        automations = await engine.all
        runs = await engine.history
        preferences = await engine.currentPreferences
    }

    private func describe(_ automation: Automation) -> String {
        let trigger: String = switch automation.trigger {
        case .manual: "Run by hand"
        case let .schedule(time, weekdays): weekdays.isEmpty ? "Every day at \(time)" : "At \(time) on \(weekdays.count) days"
        case let .interval(minutes): "Every \(minutes) minutes"
        case .event("macWoke"): "When the Mac wakes"
        case .event("networkChanged"): "When the network changes"
        case let .event(name): name
        case let .appLaunched(id): "When \(id) opens"
        case let .metricAbove(metric, value): "When \(metric) goes above \(value.formatted())"
        case .webhook: "Webhook"
        case let .unknown(type): type
        }
        let owner = automation.owner == Automation.localOwner ? "this Mac" : "a device"
        return "\(trigger) · \(automation.steps.count) steps · owned by \(owner)"
    }
}

/// The editor: name, trigger, conditions, steps from the allowed actions.
struct AutomationEditor: View {
    @State var automation: Automation
    let controls: ControlSettingsStore
    let save: (Automation) -> Void
    let cancel: () -> Void
    @State private var triggerKind = "manual"
    @State private var time = "08:00"
    @State private var minutes = 30
    @State private var bundleID = ""
    @State private var metric = "cpu.total"
    @State private var threshold = 90.0
    @State private var quietHours = false
    @State private var quietFrom = "22:00"
    @State private var quietTo = "07:00"

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Form {
                TextField("Name", text: $automation.name)
                Picker("When", selection: $triggerKind) {
                    Text("Run by hand (button on devices)").tag("manual")
                    Text("Every day at…").tag("schedule")
                    Text("Every N minutes").tag("interval")
                    Text("When the Mac wakes").tag("macWoke")
                    Text("When the network changes").tag("networkChanged")
                    Text("When an app opens").tag("app")
                    Text("When a value goes above…").tag("metric")
                    Text("Webhook (from scripts on this Mac)").tag("webhook")
                }
                switch triggerKind {
                case "schedule": TextField("Time (HH:MM)", text: $time)
                case "interval": Stepper("Every \(minutes) minutes", value: $minutes, in: 5...1440, step: 5)
                case "app": TextField("App bundle ID", text: $bundleID)
                case "metric":
                    Picker("Value", selection: $metric) {
                        Text("CPU %").tag("cpu.total")
                        Text("Memory used %").tag("memory.usedPercent")
                        Text("Disk used %").tag("disk.usedPercent")
                    }
                    TextField("Above", value: $threshold, format: .number)
                default: EmptyView()
                }
                Toggle("Not between…", isOn: $quietHours)
                if quietHours {
                    HStack { TextField("From", text: $quietFrom); TextField("To", text: $quietTo) }
                }
            }
            .formStyle(.grouped)
            Text("Steps").font(.headline)
            List {
                ForEach(Array(automation.steps.enumerated()), id: \.offset) { index, step in
                    HStack {
                        Text(StepCatalog.describe(step))
                        Spacer()
                        Button("Remove", role: .destructive) { automation.steps.remove(at: index) }
                    }
                }
            }
            .frame(minHeight: 120)
            Menu("Add Step") {
                ForEach(StepCatalog.options(controls.settings), id: \.title) { option in
                    Button(option.title) { automation.steps.append(option.step) }
                }
            }
            .disabled(automation.steps.count >= Automation.maxSteps)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                Button("Save") { save(built()) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 560, height: 560)
        .onAppear(perform: load)
    }

    private func load() {
        switch automation.trigger {
        case .manual: triggerKind = "manual"
        case let .schedule(t, _): triggerKind = "schedule"; time = t
        case let .interval(m): triggerKind = "interval"; minutes = m
        case let .event(name): triggerKind = name
        case let .appLaunched(id): triggerKind = "app"; bundleID = id
        case let .metricAbove(m, v): triggerKind = "metric"; metric = m; threshold = v
        case .webhook: triggerKind = "webhook"
        case .unknown: triggerKind = "manual"
        }
        if case let .timeBetween(from, to)? = automation.conditions.first(where: { if case .timeBetween = $0 { true } else { false } }) {
            quietHours = true
            // Stored as the allowed window; shown as the quiet window.
            quietFrom = to
            quietTo = from
        }
    }

    private func built() -> Automation {
        var result = automation
        switch triggerKind {
        case "schedule": result.trigger = .schedule(time: time, weekdays: [])
        case "interval": result.trigger = .interval(minutes: minutes)
        case "macWoke", "networkChanged": result.trigger = .event(triggerKind)
        case "app": result.trigger = .appLaunched(bundleID: bundleID)
        case "metric": result.trigger = .metricAbove(metric: metric, value: threshold)
        case "webhook":
            if case .webhook = automation.trigger {} else { result.trigger = .webhook(hookID: UUID()) }
        default: result.trigger = .manual
        }
        result.conditions.removeAll { if case .timeBetween = $0 { true } else { false } }
        if quietHours { result.conditions.append(.timeBetween(from: quietTo, to: quietFrom)) }
        return result
    }
}

/// The actions a step can take, from what the Mac user allowed.
enum StepCatalog {
    struct Option {
        let title: String
        let step: AutomationStep
    }

    static func options(_ settings: ControlSettings) -> [Option] {
        var options = [
            Option(title: "Show an alert", step: AutomationStep(op: .notificationsPost, params: ["title": .string("MacBridge")])),
            Option(title: "Set volume to 20%", step: AutomationStep(op: .audioSetVolume, params: ["value": .number(20)])),
            Option(title: "Set volume to 50%", step: AutomationStep(op: .audioSetVolume, params: ["value": .number(50)])),
            Option(title: "Mute", step: AutomationStep(op: .audioSetMute, params: ["muted": .bool(true)])),
            Option(title: "Unmute", step: AutomationStep(op: .audioSetMute, params: ["muted": .bool(false)])),
            Option(title: "Play or pause", step: AutomationStep(op: .mediaKey, params: ["key": .string("playPause")])),
        ]
        options += settings.launchableApps.map { id in
            Option(title: "Open \(id.split(separator: ".").last.map(String.init) ?? id)", step: AutomationStep(op: .appsLaunch, params: ["bundleID": .string(id)]))
        }
        options += settings.shortcuts.map { name in
            Option(title: "Run Shortcut “\(name)”", step: AutomationStep(op: .shortcutsRun, params: ["name": .string(name)]))
        }
        return options
    }

    static func describe(_ step: AutomationStep) -> String {
        let params = step.params.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
        return params.isEmpty ? step.op.rawValue : "\(step.op.rawValue) (\(params))"
    }
}

/// Shown once after a webhook is created (docs 6.9).
struct WebhookSecretView: View {
    let hookID: UUID
    let secret: Data
    let port: UInt16
    let done: () -> Void

    var body: some View {
        let hex = secret.map { String(format: "%02x", $0) }.joined()
        let example = """
        TS=$(date +%s); BODY='{}'
        SIG=$(printf '%s' "$TS.$BODY" | openssl dgst -sha256 -hmac "$(echo \(hex) | xxd -r -p)" | sed 's/.* //')
        curl -X POST -H "X-MacBridge-Timestamp: $TS" -H "X-MacBridge-Signature: $SIG" -d "$BODY" http://127.0.0.1:\(port)/hooks/\(hookID.uuidString)
        """
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Text("Webhook created").font(.title3.bold())
            Text("Copy the secret now: it isn't shown again.")
            Text(hex).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            Text("Example").font(.headline)
            Text(example).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            HStack {
                Button("Copy Secret") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(hex, forType: .string)
                }
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 620)
    }
}
