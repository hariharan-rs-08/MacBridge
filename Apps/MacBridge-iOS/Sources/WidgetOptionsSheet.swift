import BridgeDesign
import BridgeProtocol
import CompanionHost
import CompanionRenderer
import SwiftUI

/// A placed widget's options (S08Options): built only from the three parts
/// a definition may ask for (picker, toggle, slider), with a live preview of
/// the card above. Done saves them with the dashboard; Close leaves them.
struct WidgetOptionsSheet: View {
    let entry: DashboardWidget
    let widget: ValidatedWidget
    let source: LiveWidgets
    let save: ([String: ParamValue]) -> Void
    @State private var values: [String: ParamValue]
    @Environment(\.dismiss) private var dismiss

    init(entry: DashboardWidget, widget: ValidatedWidget, source: LiveWidgets, save: @escaping ([String: ParamValue]) -> Void) {
        self.entry = entry
        self.widget = widget
        self.source = source
        self.save = save
        _values = State(initialValue: widget.resolvedConfiguration(entry.configuration))
    }

    private var size: WidgetSize { widget.fitting(entry.size) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    preview
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    ForEach(widget.options) { option in
                        row(option)
                    }
                } footer: {
                    Text("Options are saved with this dashboard.")
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                }
            }
            .navigationTitle(Text("\(widget.title) Options"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if values != widget.resolvedConfiguration(entry.configuration) {
                            Log.ui.info("Options saved for \(widget.id, privacy: .public)")
                            save(values)
                        }
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The card at its size, with the options as chosen so far.
    private var preview: some View {
        var placed = entry
        placed.configuration = values
        return WidgetCard(widget: widget, placed: placed, source: source)
            .frame(maxWidth: size == .small ? 178 : .infinity)
            .frame(minHeight: size == .large ? 340 : 172)
            .frame(maxWidth: .infinity)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("Preview"))
            .padding(.vertical, Theme.Spacing.tight)
    }

    @ViewBuilder
    private func row(_ option: WidgetOption) -> some View {
        switch option.kind {
        case .picker:
            Picker(option.title, selection: text(option.key)) {
                ForEach(choices(option)) { choice in
                    Text(choice.label).tag(choice.id)
                }
            }
        case .toggle:
            Toggle(option.title, isOn: flag(option.key))
        case .slider:
            slider(option)
        }
    }

    // MARK: - Slider

    private func slider(_ option: WidgetOption) -> some View {
        let low = option.range?.first ?? 0
        let high = max(option.range?.last ?? 100, low + 1)
        let step = option.step ?? 1
        let value = number(option.key)
        let shown = Self.format(value.wrappedValue, option.format)
        return VStack(alignment: .leading, spacing: Theme.Spacing.close) {
            sentence(option, shown)
            Slider(value: value, in: low...high, step: step) {
                Text(option.title)
            } minimumValueLabel: {
                Text(Self.format(low, option.format)).font(.footnote).foregroundStyle(Theme.secondaryLabel)
            } maximumValueLabel: {
                Text(Self.format(high, option.format)).font(.footnote).foregroundStyle(Theme.secondaryLabel)
            }
            .accessibilityValue(Text(shown))
        }
    }

    /// "Warn when free space is under {value}": the words on the left and
    /// the value on the right, as in the design; elsewhere `{value}` in place.
    @ViewBuilder
    private func sentence(_ option: WidgetOption, _ shown: String) -> some View {
        let sentence = option.sentence ?? option.title
        if sentence.hasSuffix("{value}") {
            LabeledContent {
                Text(shown).monospacedDigit()
            } label: {
                Text(String(sentence.dropLast("{value}".count)).trimmingCharacters(in: .whitespaces))
            }
        } else if sentence.contains("{value}") {
            Text(sentence.replacingOccurrences(of: "{value}", with: shown))
        } else {
            LabeledContent(sentence) { Text(shown).monospacedDigit() }
        }
    }

    /// A slider value as the widget's format shows it ("50 GB").
    static func format(_ value: Double, _ format: ValueFormat?) -> String {
        switch format {
        case .percent?:
            (value / 100).formatted(.percent.precision(.fractionLength(0)))
        case .bytes?, .storage?:
            // Option values are disk sizes so far: Finder units.
            Int64(max(0, value)).formatted(.byteCount(style: .file, spellsOutZero: false))
        case .bytesPerSecond?:
            Int64(max(0, value)).formatted(.byteCount(style: .decimal, spellsOutZero: false)) + "/s"
        case .celsius?:
            Measurement(value: value, unit: UnitTemperature.celsius)
                .formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(0))))
        case .duration?:
            Duration.seconds(value).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
        case .number?, nil:
            value.formatted(.number.precision(.fractionLength(0...1)))
        }
    }

    // MARK: - Picker choices

    /// Fixed choices, or rows (`id`, `label`) from the Mac's state; the
    /// current value is always one of them.
    private func choices(_ option: WidgetOption) -> [OptionChoice] {
        var list = option.choices ?? []
        if list.isEmpty, let binding = option.choicesFrom {
            let rows: [Row] = switch binding {
            case let .state(path): source.state(for: path)?.rows ?? []
            case let .collection(id): source.collection(for: id)
            case .metric, .item: []
            }
            list = rows.compactMap { row in
                guard let id = row.stableID else { return nil }
                if case let .string(label)? = row["label"] { return OptionChoice(id: id, label: label) }
                return OptionChoice(id: id, label: id)
            }
        }
        if case let .string(current)? = values[option.key], !list.contains(where: { $0.id == current }) {
            list.insert(OptionChoice(id: current, label: current), at: 0)
        }
        return list
    }

    // MARK: - Bindings

    private func text(_ key: String) -> Binding<String> {
        Binding {
            if case let .string(value)? = values[key] { value } else { "" }
        } set: { values[key] = .string($0) }
    }

    private func flag(_ key: String) -> Binding<Bool> {
        Binding {
            if case let .bool(value)? = values[key] { value } else { false }
        } set: { values[key] = .bool($0) }
    }

    private func number(_ key: String) -> Binding<Double> {
        Binding {
            if case let .number(value)? = values[key] { value } else { 0 }
        } set: { values[key] = .number($0) }
    }
}
