import BridgeDesign
import BridgeProtocol
import CompanionHost
import CompanionRenderer
import SwiftUI
import UserNotifications

// MARK: - Automations (S15)

/// The Mac's automations (FR-10): switch automatic ones on or off, run the others by hand.
struct AutomationsScreen: View {
    let model: AutomationsModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isTabRoot) private var isTabRoot

    var body: some View {
        NavigationStack {
            AutomationsList(automations: model.automations, runs: model.runs, lastResult: model.lastResult,
                            owns: { model.owns($0) },
                            run: { await model.run($0) },
                            setEnabled: { await model.setEnabled($0, $1) })
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("New Automation", systemImage: "plus") { adding = true }
                    }
                    if !isTabRoot { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                }
                .sheet(isPresented: $adding) {
                    NewAutomationSheet(load: { await model.templates() }, create: { await model.create(from: $0) })
                }
        }
    }

    @State private var adding = false
}

// MARK: - New Automation (prototype)

/// "Start from an example. You can change it later." The Mac supplies the
/// examples; each one added is owned by this device.
struct NewAutomationSheet: View {
    let load: () async -> [AutomationTemplate]?
    let create: (AutomationTemplate) async -> String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColour) private var appColour
    @State private var templates: [AutomationTemplate]?
    @State private var loaded = false
    @State private var added: Set<String> = []
    @State private var adding: String?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let templates {
                        ForEach(templates) { row($0) }
                    } else if loaded {
                        Text("Couldn’t load examples from the Mac.").foregroundStyle(Theme.secondaryLabel)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: Theme.Spacing.close) {
                        if let failure {
                            Label(failure, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.label)
                                .symbolRenderingMode(.multicolor)
                        }
                        Text("Start from an example. You can change it later.")
                    }
                }
            }
            .navigationTitle("New Automation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                templates = await load()
                loaded = true
            }
            .sensoryFeedback(.success, trigger: added.count)
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ template: AutomationTemplate) -> some View {
        HStack(spacing: Theme.Spacing.medium) {
            Image(systemName: template.symbol)
                .font(.title3)
                .foregroundStyle(appColour.text)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(template.name).font(.body)
                Text(template.summary).font(.footnote).foregroundStyle(Theme.secondaryLabel)
            }
            Spacer(minLength: 8)
            if added.contains(template.id) {
                Label("Added", systemImage: "checkmark")
                    .labelStyle(.titleAndIcon)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
            } else if adding == template.id {
                ProgressView()
            } else {
                Button("Add") {
                    Task {
                        adding = template.id
                        failure = await create(template)
                        if failure == nil { added.insert(template.id) }
                        adding = nil
                    }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(appColour.text)
                .disabled(adding != nil)
                .accessibilityLabel("Add \(template.name)")
            }
        }
        .frame(minHeight: Theme.minimumTarget)
        .accessibilityElement(children: .combine)
    }
}

/// The list itself, from plain values (previews use it directly).
struct AutomationsList: View {
    let automations: [Automation]
    let runs: [AutomationRun]
    var lastResult: String?
    let owns: (Automation) -> Bool
    let run: (Automation) async -> Void
    let setEnabled: (Automation, Bool) async -> Void
    @State private var running: Set<UUID> = []

    private var automatic: [Automation] { automations.filter { $0.trigger != .manual } }
    private var byHand: [Automation] { automations.filter { $0.trigger == .manual } }

    var body: some View {
        List {
            if automations.isEmpty {
                Section {
                    Text("None yet. Create them in MacBridge on the Mac (menu › Automations).")
                        .foregroundStyle(Theme.secondaryLabel)
                }
            }
            if !automatic.isEmpty {
                Section("Automatic") {
                    ForEach(automatic) { automation in
                        row(automation) {
                            if owns(automation) {
                                Toggle(automation.name, isOn: Binding(get: { automation.enabled },
                                                                      set: { on in Task { await setEnabled(automation, on) } }))
                                    .labelsHidden()
                                    .frame(minWidth: Theme.minimumTarget, minHeight: Theme.minimumTarget)
                            } else {
                                // Only the device that made it can switch it (docs 6.8).
                                Text(automation.enabled ? "On" : "Off")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondaryLabel)
                                    .accessibilityLabel(automation.enabled ? "On. Change it on the Mac." : "Off. Change it on the Mac.")
                            }
                        }
                    }
                }
            }
            if !byHand.isEmpty {
                Section {
                    ForEach(byHand) { automation in
                        row(automation) {
                            if running.contains(automation.id) {
                                ProgressView().frame(minWidth: 76, minHeight: Theme.minimumTarget)
                            } else {
                                Button("Run") {
                                    running.insert(automation.id)
                                    Task {
                                        await run(automation)
                                        running.remove(automation.id)
                                    }
                                }
                                .buttonStyle(.stateCapsule(.tinted))
                                .disabled(!automation.enabled)
                                .accessibilityLabel("Run \(automation.name)")
                            }
                        }
                    }
                } header: {
                    Text("Run by hand")
                } footer: {
                    if let lastResult { Text(lastResult) }
                }
            }
            Section {
                NavigationLink("Run History") { RunHistoryList(runs: runs) }
            }
        }
        .navigationTitle("Automations")
    }

    private func row<Trailing: View>(_ automation: Automation, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: Theme.Spacing.medium) {
            Image(systemName: AutomationText.symbol(automation.trigger))
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(automation.name).font(.headline).foregroundStyle(Theme.label)
                Text(automation.enabled ? AutomationText.schedule(automation.trigger)
                                        : automation.disabledReason ?? AutomationText.schedule(automation.trigger))
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryLabel)
                LastResultLine(run: runs.filter { $0.automationID == automation.id }.max { $0.started < $1.started })
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing()
        }
        .padding(.vertical, 2)
    }
}

/// The last run with a tick or a triangle plus words.
struct LastResultLine: View {
    let run: AutomationRun?

    var body: some View {
        if let run {
            let style = AutomationText.outcome(run.outcome)
            HStack(spacing: Theme.Spacing.tight) {
                Image(systemName: style.symbol).accessibilityHidden(true)
                Text(AutomationText.lastRun(run))
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(style.colour)
        } else {
            Text("Hasn’t run yet").font(.footnote).foregroundStyle(Theme.secondaryLabel)
        }
    }
}

// MARK: - Run history (S15History)

struct RunHistoryList: View {
    let runs: [AutomationRun]

    var body: some View {
        List {
            ForEach(DayGroup<AutomationRun>.group(runs, by: \.started)) { group in
                Section(group.title) {
                    ForEach(group.items) { run in
                        historyRow(run)
                    }
                }
            }
        }
        .overlay {
            if runs.isEmpty { ContentUnavailableView("No runs yet", systemImage: "clock") }
        }
        .navigationTitle("Run History")
    }

    private func historyRow(_ run: AutomationRun) -> some View {
        let style = AutomationText.outcome(run.outcome)
        let why = AutomationText.why(run)
        return HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.medium) {
            Image(systemName: style.symbol)
                .foregroundStyle(style.colour)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.related) {
                    Text(run.name).foregroundStyle(Theme.label)
                    Spacer(minLength: 8)
                    Text(run.started, format: .dateTime.hour().minute())
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                }
                if let why {
                    Text(why).font(.subheadline).foregroundStyle(Theme.secondaryLabel)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [run.name, style.word, run.started.formatted(.dateTime.hour().minute()), why]
            .compactMap { $0 }.joined(separator: ", ")))
    }
}

/// Words and symbols for automations and their runs.
enum AutomationText {
    struct OutcomeStyle {
        let symbol: String
        let colour: Color
        let word: String
    }

    static func outcome(_ outcome: String) -> OutcomeStyle {
        switch outcome {
        case "succeeded": OutcomeStyle(symbol: "checkmark", colour: Theme.normal, word: String(localized: "Done"))
        case "failed", "refused": OutcomeStyle(symbol: "exclamationmark.triangle", colour: Theme.critical, word: String(localized: "Failed"))
        case "skipped": OutcomeStyle(symbol: "minus.circle", colour: Theme.secondaryLabel, word: String(localized: "Skipped"))
        default: OutcomeStyle(symbol: "xmark", colour: Theme.secondaryLabel, word: String(localized: "Stopped"))
        }
    }

    /// "Today at 09:00", "Failed yesterday at 23:30", "Dec 18 at 14:20".
    static func lastRun(_ run: AutomationRun, now: Date = .now) -> String {
        let when = relative(run.started, now: now)
        switch run.outcome {
        case "succeeded": return when.prefix(1).uppercased() + when.dropFirst()
        case "failed", "refused": return String(localized: "Failed \(when)")
        case "skipped": return String(localized: "Skipped \(when)")
        default: return String(localized: "Stopped \(when)")
        }
    }

    /// "today at 09:00", "yesterday at 18:42", "Dec 18 at 14:20" (the device's 12/24-hour setting).
    static func relative(_ date: Date, now: Date = .now) -> String {
        let time = date.formatted(.dateTime.hour().minute())
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "today at \(time)") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "yesterday at \(time)")
        }
        return String(localized: "\(date.formatted(.dateTime.month(.abbreviated).day())) at \(time)")
    }

    /// One sentence on what went wrong; nil for a run that worked.
    static func why(_ run: AutomationRun) -> String? {
        guard run.outcome != "succeeded" else { return nil }
        if let detail = run.detail, !detail.isEmpty { return detail }
        return switch run.outcome {
        case "refused": String(localized: "The Mac didn’t allow it.")
        case "skipped": String(localized: "Its conditions weren’t met.")
        case "cancelled": String(localized: "It was stopped.")
        default: String(localized: "It didn’t finish.")
        }
    }

    static func schedule(_ trigger: AutomationTrigger) -> String {
        switch trigger {
        case .manual:
            return String(localized: "Runs when you tap Run")
        case let .schedule(time, weekdays):
            let at = clock(time)
            if weekdays.isEmpty || Set(weekdays) == Set(1...7) { return String(localized: "Every day at \(at)") }
            if Set(weekdays) == Set(2...6) { return String(localized: "Weekdays at \(at)") }
            if Set(weekdays) == [1, 7] { return String(localized: "Weekends at \(at)") }
            let symbols = Calendar.current.shortWeekdaySymbols
            let days = weekdays.sorted().compactMap { (1...7).contains($0) ? symbols[$0 - 1] : nil }
            return String(localized: "\(days.formatted(.list(type: .and))) at \(at)")
        case let .interval(minutes):
            if minutes % 60 == 0 {
                return minutes == 60 ? String(localized: "Every hour") : String(localized: "Every \(minutes / 60) hours")
            }
            return String(localized: "Every \(minutes) min")
        case .event("macWoke"):
            return String(localized: "When the Mac wakes")
        case .event("networkChanged"):
            return String(localized: "When the Mac’s network changes")
        case .event:
            return String(localized: "On a Mac event")
        case .appLaunched:
            return String(localized: "When an app opens")
        case let .metricAbove(metric, value):
            return String(localized: "When \(metric) goes above \(value.formatted())")
        case .webhook:
            return String(localized: "When its web link is called")
        case .unknown:
            return String(localized: "Needs a newer app")
        }
    }

    static func symbol(_ trigger: AutomationTrigger) -> String {
        switch trigger {
        case .manual: "hand.tap"
        case .schedule: "clock"
        case .interval: "repeat"
        case .event("macWoke"): "sunrise"
        case .event: "desktopcomputer"
        case .appLaunched: "app.badge"
        case .metricAbove: "gauge.with.dots.needle.67percent"
        case .webhook: "link"
        case .unknown: "questionmark.circle"
        }
    }

    /// "09:00" from the Mac, shown in the device's 12/24-hour style.
    static func clock(_ time: String) -> String {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2,
              let date = Calendar.current.date(from: DateComponents(hour: parts[0], minute: parts[1]))
        else { return time }
        return date.formatted(.dateTime.hour().minute())
    }
}

/// Items grouped by day, newest first: Today, Yesterday, then dates.
struct DayGroup<Item: Identifiable>: Identifiable {
    let day: Date
    let title: String
    let items: [Item]
    var id: Date { day }

    static func group(_ items: [Item], by date: KeyPath<Item, Date>, now: Date = .now) -> [DayGroup] {
        let calendar = Calendar.current
        let byDay = Dictionary(grouping: items) { calendar.startOfDay(for: $0[keyPath: date]) }
        return byDay.keys.sorted(by: >).map { day in
            let title: String = if calendar.isDate(day, inSameDayAs: now) {
                String(localized: "Today")
            } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
                String(localized: "Yesterday")
            } else {
                day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            }
            return DayGroup(day: day, title: title, items: byDay[day, default: []].sorted { $0[keyPath: date] > $1[keyPath: date] })
        }
    }
}

// MARK: - Alerts (S16)

/// Which alerts were read or deleted on this device. The Mac keeps no read
/// state and has no delete, so both stay here, per alert ID.
@MainActor
@Observable
final class AlertReadState {
    private(set) var read: Set<UUID>
    private(set) var deleted: Set<UUID>
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        read = Set((defaults.stringArray(forKey: "alerts.read") ?? []).compactMap(UUID.init(uuidString:)))
        deleted = Set((defaults.stringArray(forKey: "alerts.deleted") ?? []).compactMap(UUID.init(uuidString:)))
    }

    func isRead(_ alert: AlertRecord) -> Bool { read.contains(alert.id) }

    func markRead(_ alerts: [AlertRecord]) {
        read.formUnion(alerts.map(\.id))
        save()
    }

    func delete(_ alert: AlertRecord) {
        deleted.insert(alert.id)
        read.insert(alert.id)
        save()
        Log.ui.info("Alert \(alert.id, privacy: .public) deleted on this device")
    }

    /// Forgets IDs the Mac no longer sends, so the lists stay small.
    func prune(keeping alerts: [AlertRecord]) {
        guard !alerts.isEmpty else { return }
        let ids = Set(alerts.map(\.id))
        let keptRead = read.intersection(ids), keptDeleted = deleted.intersection(ids)
        guard keptRead != read || keptDeleted != deleted else { return }
        read = keptRead
        deleted = keptDeleted
        save()
    }

    private func save() {
        defaults.set(read.map(\.uuidString), forKey: "alerts.read")
        defaults.set(deleted.map(\.uuidString), forKey: "alerts.deleted")
    }
}

/// FR-11 6a: the Mac's alerts.
struct AlertsScreen: View {
    let model: AutomationsModel
    @Environment(AlertReadState.self) private var readState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isTabRoot) private var isTabRoot

    var body: some View {
        NavigationStack {
            AlertsList(alerts: model.alerts, state: readState)
                .toolbar {
                    if !isTabRoot { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                }
        }
    }
}

struct AlertsList: View {
    let alerts: [AlertRecord]
    let state: AlertReadState
    @Environment(\.appColour) private var colour
    @ScaledMetric(relativeTo: .body) private var dot: CGFloat = 10

    private var visible: [AlertRecord] { alerts.filter { !state.deleted.contains($0.id) } }

    var body: some View {
        List {
            ForEach(DayGroup<AlertRecord>.group(visible, by: \.time)) { group in
                Section(group.title) {
                    ForEach(group.items) { alert in
                        row(alert)
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) { state.delete(alert) }
                                    .tint(Theme.criticalFill)
                            }
                            .swipeActions(edge: .leading) {
                                if !state.isRead(alert) {
                                    Button("Mark as Read", systemImage: "envelope.open") { state.markRead([alert]) }
                                        .tint(colour.fill)
                                }
                            }
                    }
                }
            }
        }
        .overlay {
            if visible.isEmpty {
                ContentUnavailableView("No alerts", systemImage: "bell.slash",
                                       description: Text("Finished builds, failed tests and warnings appear here."))
            }
        }
        .navigationTitle("Alerts")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Read All") { state.markRead(visible) }
                    .disabled(visible.allSatisfy { state.isRead($0) })
            }
        }
        .onAppear { state.prune(keeping: alerts) }
    }

    private func row(_ alert: AlertRecord) -> some View {
        let unread = !state.isRead(alert)
        let time = alert.time.formatted(.dateTime.hour().minute())
        return HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.row) {
            Circle()
                .fill(unread ? colour.fill : .clear)
                .frame(width: dot, height: dot)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.related) {
                    Text(alert.title)
                        .fontWeight(unread ? .semibold : .regular)
                        .foregroundStyle(Theme.label)
                    Spacer(minLength: 8)
                    Text(time)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryLabel)
                        .lineLimit(1)
                }
                if let body = alert.body {
                    Text(body).font(.subheadline).foregroundStyle(Theme.secondaryLabel)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unread ? Text("Unread: \(alert.title)") : Text(verbatim: alert.title))
        .accessibilityValue(Text(verbatim: [alert.body, time].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAction(named: "Mark as Read") { state.markRead([alert]) }
        .accessibilityAction(named: "Delete") { state.delete(alert) }
    }
}

/// Local notifications for alerts while the app runs (FR-11 6a).
enum LocalAlerts {
    static func show(_ alert: AlertRecord) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else {
                Log.ui.info("Alert \(alert.id, privacy: .public) not shown: notifications not allowed")
                return
            }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            if let body = alert.body { content.body = body }
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: alert.id.uuidString, content: content, trigger: nil)) { error in
                if let error { Log.ui.error("Alert notification failed: \(String(describing: error), privacy: .public)") }
            }
        }
    }
}

// MARK: - Previews

private enum Sample {
    static func at(_ hour: Int, _ minute: Int, daysAgo: Int = 0) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? .now
    }
    static let start = Automation(name: "Start of the day", owner: "local", trigger: .schedule(time: "09:00", weekdays: []), steps: [])
    static let battery = Automation(name: "Low battery warning", owner: "local", trigger: .event("macWoke"), steps: [])
    static let night = Automation(name: "Quit apps at night", owner: "local", trigger: .schedule(time: "23:30", weekdays: []), steps: [])
    static let clean = Automation(name: "Clean build", owner: "local", trigger: .manual, steps: [])
    static let present = Automation(name: "Presentation mode", owner: "local", trigger: .manual, steps: [])
    static let automations = [start, battery, night, clean, present]
    static let runs = [
        AutomationRun(automationID: start.id, name: start.name, trigger: "schedule", started: at(9, 0), outcome: "succeeded"),
        AutomationRun(automationID: clean.id, name: clean.name, trigger: "manual", started: at(8, 41), outcome: "failed",
                      detail: "Xcode wasn’t running."),
        AutomationRun(automationID: night.id, name: night.name, trigger: "schedule", started: at(23, 30, daysAgo: 1), outcome: "failed",
                      detail: "Pages had unsaved changes and stayed open."),
        AutomationRun(automationID: battery.id, name: battery.name, trigger: "event", started: at(18, 42, daysAgo: 1), outcome: "succeeded"),
        AutomationRun(automationID: present.id, name: present.name, trigger: "manual", started: at(14, 20, daysAgo: 8), outcome: "succeeded"),
    ]
    static let alerts = [
        AlertRecord(time: at(10, 24), kind: "alert", title: "Tests failed", body: "2 of 216 tests failed in Harbor."),
        AlertRecord(time: at(9, 58), kind: "alert", title: "Memory pressure is high", body: "Studio Mac is using 15.1 of 16 GB."),
        AlertRecord(time: at(17, 32, daysAgo: 1), kind: "alert", title: "Build finished", body: "Harbor built in 1 min 48 s."),
        AlertRecord(time: at(8, 15, daysAgo: 1), kind: "device", title: "Mac restarted", body: "Studio Mac is connected again."),
    ]
}

#Preview("Automations") {
    NavigationStack {
        AutomationsList(automations: Sample.automations, runs: Sample.runs,
                        owns: { $0.trigger != .manual }, run: { _ in }, setEnabled: { _, _ in })
    }
    .appColour(.macBridge)
}

#Preview("New Automation") {
    NewAutomationSheet(load: {
        [AutomationTemplate(id: "quiet", name: "Quiet evening", summary: "Every day at 21:00", symbol: "moon", isAutomatic: true),
         AutomationTemplate(id: "battery", name: "Battery is full", summary: "When the battery reaches 100%", symbol: "battery.100percent.bolt", isAutomatic: true),
         AutomationTemplate(id: "present", name: "Presentation mode", summary: "Run it from the list", symbol: "play.rectangle", isAutomatic: false)]
    }, create: { _ in nil })
    .appColour(.macBridge)
}

#Preview("Run History") {
    NavigationStack { RunHistoryList(runs: Sample.runs) }
        .appColour(.macBridge)
}

#Preview("Alerts") {
    NavigationStack { AlertsList(alerts: Sample.alerts, state: AlertReadState(defaults: UserDefaults(suiteName: "preview") ?? .standard)) }
        .appColour(.macBridge)
}

#Preview("No alerts") {
    NavigationStack { AlertsList(alerts: [], state: AlertReadState(defaults: UserDefaults(suiteName: "preview") ?? .standard)) }
        .appColour(.macBridge)
}
