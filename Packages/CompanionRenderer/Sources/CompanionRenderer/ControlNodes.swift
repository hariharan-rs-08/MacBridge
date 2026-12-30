import BridgeDesign
import BridgeProtocol
import SwiftUI

struct ButtonView: View {
    let node: ButtonNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour
    @Environment(\.detailButtons) private var detailButtons

    /// Red means something stops, closes or is deleted (D6). The Mac says so
    /// (`ButtonNode.role`, level 7); these guess it for older Mac apps.
    static let destructiveOperations: Set<String> = ["processes.quit", "developer.simulators.shutdown"]
    static let destructiveWords: Set<String> = ["quit", "force quit", "shut down", "stop", "delete", "remove", "eject"]

    static func isDestructive(_ node: ButtonNode) -> Bool {
        if let role = node.role { return role == .destructive }
        return destructiveOperations.contains(node.action.op) || destructiveWords.contains(node.label.lowercased())
    }

    private var isDestructive: Bool { Self.isDestructive(node) }

    /// "Quitting…" while the Mac works on it (S14Send).
    static func progressText(_ node: ButtonNode) -> String { node.progressLabel ?? progressVerb(node.label) }

    private var iconOnly: Bool { node.iconOnly == true && node.symbol != nil }

    /// Rows show sending, done and failed in place of the button (S14);
    /// transport keys outside a list don't.
    private var showsState: Bool { row != nil || !iconOnly }

    var body: some View {
        let state = showsState ? source.actionState(node.action.op, rowID: row?.stableID) : .idle
        Group {
            switch state {
            case .idle: button
            case .sending: sending
            case .done: done
            case .failed: failed
            }
        }
        .frame(maxWidth: detailButtons ? .infinity : nil, minHeight: detailButtons ? 52 : Theme.minimumTarget)
        .animation(.default, value: state)
    }

    private func perform() {
        Log.renderer.debug("Button dispatched \(node.action.op, privacy: .public)")
        source.perform(node.action, controlValue: nil, row: row)
    }

    @ViewBuilder
    private var button: some View {
        let unavailable = !source.isAvailable(node.action.op) || source.isPending(node.action.op)
        if iconOnly, let symbol = node.symbol, let look = node.style {
            GlassCircleButton(symbol: symbol, label: node.label, prominent: look == .glassProminent,
                              dimmed: node.disabled == true, action: perform)
                .disabled(unavailable || node.disabled == true)
        } else if iconOnly, let symbol = node.symbol {
            // Every button is glass (2026-12-26): icons in a circle,
            // a smaller one in a list row.
            GlassCircleButton(symbol: symbol, label: node.label, prominent: false, dimmed: node.disabled == true,
                              destructive: isDestructive, side: row == nil ? GlassCircleButton.side : 34, action: perform)
                .disabled(unavailable || node.disabled == true)
        } else {
            // Text in a glass capsule (Open, Quit, Run, Start, Stop).
            GlassCapsuleButton(Text(node.label), placement: detailButtons ? .sheet : (row == nil ? .card : .row),
                               destructive: isDestructive, action: perform)
                .disabled(unavailable || node.disabled == true)
        }
    }

    private var sending: some View {
        HStack(spacing: Theme.Spacing.close) {
            ProgressView().controlSize(.small).tint(appColour.fill)
            if !iconOnly {
                Text(Self.progressText(node)).font(.subheadline).foregroundStyle(Theme.secondaryLabel)
            }
        }
        .frame(minWidth: Theme.minimumTarget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.progressText(node))
    }

    private var done: some View {
        Label(String(localized: "Done", bundle: .module), systemImage: "checkmark")
            .labelStyle(iconOnly ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(TightLabelStyle()))
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.normal)
            .frame(minWidth: Theme.minimumTarget)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "\(node.label): Done", bundle: .module))
    }

    /// "Failed" stays until the next action; tapping it tries again.
    private var failed: some View {
        Button(action: perform) {
            Label(String(localized: "Failed", bundle: .module), systemImage: "exclamationmark.triangle")
                .labelStyle(iconOnly ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(TightLabelStyle()))
                .font(.footnote.weight(.semibold))
                .frame(minWidth: Theme.minimumTarget, minHeight: Theme.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.critical)
        .disabled(!source.isAvailable(node.action.op))
        .accessibilityLabel(String(localized: "\(node.label): Failed", bundle: .module))
        .accessibilityHint(String(localized: "Tries again.", bundle: .module))
    }

    /// The progress text for older Mac apps, from the English label.
    static func progressVerb(_ label: String) -> String {
        switch label.lowercased() {
        case "quit", "force quit": String(localized: "Quitting…", bundle: .module)
        case "open": String(localized: "Opening…", bundle: .module)
        case "open music": String(localized: "Opening Music…", bundle: .module)
        case "run": String(localized: "Running…", bundle: .module)
        case "boot": String(localized: "Booting…", bundle: .module)
        case "shut down": String(localized: "Shutting down…", bundle: .module)
        case "start": String(localized: "Starting…", bundle: .module)
        case "stop": String(localized: "Stopping…", bundle: .module)
        default: String(localized: "Sending…", bundle: .module)
        }
    }
}

private struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

struct SliderView: View {
    let node: SliderNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour
    @Environment(\.widgetsAreStale) private var stale
    @State private var dragging: Double?
    @State private var editing = false
    @State private var lastSent: (value: Double, at: Date)?
    @State private var trailing: Task<Void, Never>?

    /// While dragging, the Mac follows: at most 5 values a second, and
    /// always the last one (the Mac limits a device to 10 a second).
    static let sendInterval: TimeInterval = 0.2

    private func send(_ value: Double) {
        trailing?.cancel()
        trailing = nil
        guard lastSent?.value != value else {
            if !editing { dragging = nil }
            return
        }
        let wait = Self.sendInterval - Date().timeIntervalSince(lastSent?.at ?? .distantPast)
        if wait <= 0 {
            dispatch(value)
        } else {
            trailing = Task {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                dispatch(value)
            }
        }
    }

    private func dispatch(_ value: Double) {
        lastSent = (value, Date())
        Log.renderer.debug("Slider dispatched \(node.action.op, privacy: .public)")
        source.perform(node.action, controlValue: .number(value), row: row)
        // Show the Mac's value again once the last one is sent.
        if !editing { dragging = nil }
    }

    var body: some View {
        let lower = node.range[0], upper = node.range[1]
        let current = dragging ?? min(max(currentValue(node.bind, source, row: row) ?? lower, lower), upper)
        let format = node.format ?? .number
        VStack(alignment: .leading, spacing: 2) {
            if node.symbol == nil {
            HStack(alignment: .firstTextBaseline) {
                Text(node.label).font(.footnote).foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Formatting.string(current, format))
                    .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.label)
            }
            .accessibilityHidden(true)
            }
            HStack(spacing: Theme.Spacing.row) {
            // Rounded here, not with Slider's `step:`, which draws a tick per step.
            let step = node.step ?? (upper - lower) / 100
            Slider(
                value: Binding(get: { current }, set: {
                    let value = min(max(($0 / step).rounded() * step, lower), upper)
                    dragging = value
                    send(value)
                }),
                in: lower...upper
            ) {
                Text(node.label)
            } onEditingChanged: { isEditing in
                editing = isEditing
                if !isEditing, let value = dragging { send(value) }
            }
            .tint(appColour.fill)
            .frame(minHeight: Theme.minimumTarget)
            .accessibilityValue(spoken(Formatting.string(current, format), stale: stale))
            if let symbol = node.symbol {
                // Level 3: a symbol after the track instead of the label (WMedia).
                // The waves fill with the value, like the system volume slider.
                Image(systemName: symbol, variableValue: upper > lower ? (current - lower) / (upper - lower) : 1)
                    .font(.body)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(minWidth: 28)
                    .animation(.default, value: current)
                    .accessibilityHidden(true)
            }
            }
        }
        .disabled(!source.isAvailable(node.action.op))
    }
}

struct ToggleView: View {
    let node: ToggleNode
    let source: any WidgetDataSource
    let row: Row?
    @Environment(\.appColour) private var appColour

    var body: some View {
        // Shows the Mac's confirmed state; changes are sent through the data
        // source, which coalesces fast repeats (S5 finding 6).
        let isOn: Bool = {
            switch node.bind {
            case let .state(path): return source.state(for: path)?.bool ?? false
            case let .item(field): if case let .bool(value) = row?[field] { return value } else { return false }
            default: return false
            }
        }()
        if node.iconOnly == true, let symbol = node.symbol {
            IconToggle(isOn: isOn, symbol: symbol, onSymbol: node.onSymbol ?? symbol, label: node.label) {
                Log.renderer.debug("Toggle dispatched \(node.action.op, privacy: .public)")
                source.perform(node.action, controlValue: .bool(!isOn), row: row)
            }
            .disabled(!source.isAvailable(node.action.op))
        } else {
        Toggle(isOn: Binding(
            get: { isOn },
            set: {
                Log.renderer.debug("Toggle dispatched \(node.action.op, privacy: .public)")
                source.perform(node.action, controlValue: .bool($0), row: row)
            }
        )) {
            Text(node.label).font(.subheadline).foregroundStyle(Theme.label)
                .lineLimit(1)
                .fixedSize()
        }
        .fixedSize(horizontal: true, vertical: false)
        .tint(appColour.fill)
        .frame(minHeight: Theme.minimumTarget)
        .disabled(!source.isAvailable(node.action.op))
        }
    }
}

struct PickerView: View {
    let node: PickerNode
    let source: any WidgetDataSource
    @Environment(\.appColour) private var appColour

    var body: some View {
        let options: [Row] = {
            guard case let .state(path) = node.options else { return [] }
            return source.state(for: path)?.rows ?? []
        }()
        let selected: String = {
            guard case let .state(path) = node.bind else { return "" }
            return source.state(for: path)?.text ?? ""
        }()
        LabeledContent {
            Picker(node.label, selection: Binding(
                get: { selected },
                set: {
                    Log.renderer.debug("Picker dispatched \(node.action.op, privacy: .public)")
                    source.perform(node.action, controlValue: .string($0), row: nil)
                }
            )) {
                ForEach(options) { option in
                    Text(option["label"].map { if case let .string(s) = $0 { s } else { $0.description } } ?? option.id)
                        .tag(option.id)
                }
            }
            .labelsHidden()
            .tint(appColour.text)
        } label: {
            Text(node.label).font(.subheadline).foregroundStyle(Theme.label)
        }
        .frame(minHeight: Theme.minimumTarget)
        .disabled(!source.isAvailable(node.action.op) || options.isEmpty)
    }
}
