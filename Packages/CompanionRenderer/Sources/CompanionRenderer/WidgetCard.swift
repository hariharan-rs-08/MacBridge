import BridgeDesign
import BridgeProtocol
import SwiftUI

/// One widget as the companion shows it: the definition's tree, its fallback,
/// an "update the app" note, or a rejection notice. Never an error screen.
///
/// A card (D3): `Theme.card` behind, 26 pt continuous corners, a title row
/// with the widget's SF Symbol and name, then the content. While
/// `\.widgetsAreStale` is set, the content fades to `Theme.staleOpacity` and
/// its controls are disabled; the title stays at full strength (S07).
///
/// Level 2: the card draws the definition's layout for the placed size,
/// with the placed widget's options applied (`UINode.applyingConfig`). A
/// list with more rows than it shows puts "All N" in the title row, which
/// opens every row in a sheet.
public struct WidgetCard: View {
    let widget: ValidatedWidget
    let source: any WidgetDataSource
    let size: WidgetSize
    let configuration: [String: ParamValue]
    @Environment(\.widgetsAreStale) private var stale
    @Environment(\.appColour) private var appColour
    @Environment(\.scenePhase) private var scenePhase
    @State private var allRowsOffer: AllRowsOffer?
    @State private var titleBadge: TitleBadge?
    @State private var titleSymbol: TitleSymbol?
    /// A built-in logo in the title row, the height of the title text.
    @ScaledMetric(relativeTo: .subheadline) private var titleIconSize: CGFloat = 15
    @State private var sheetList: SheetList?

    /// - Parameters:
    ///   - size: the placed size; the widget's nearest offered layout is drawn.
    ///   - configuration: the placed widget's stored option values
    ///     (`DashboardWidget.configuration`); defaults fill the rest.
    public init(widget: ValidatedWidget, source: any WidgetDataSource, size: WidgetSize = .medium,
                configuration: [String: ParamValue] = [:]) {
        self.widget = widget
        self.source = source
        self.size = size
        self.configuration = configuration
    }

    /// A placed dashboard widget, at its size with its options.
    public init(widget: ValidatedWidget, placed: DashboardWidget, source: any WidgetDataSource) {
        self.init(widget: widget, source: source, size: placed.size, configuration: placed.configuration)
    }

    public var body: some View {
        let options = widget.resolvedConfiguration(configuration)
        VStack(alignment: .leading, spacing: Theme.Spacing.row) {
            titleRow
            content(options)
                .environment(\.hasTitleRow, true)
                .environment(\.isCompactCard, size == .small)
                .opacity(stale ? Theme.staleOpacity : 1)
                .disabled(stale)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, Theme.Spacing.margin)
        .padding(.vertical, Theme.Spacing.block)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .environment(\.widgetTitle, widget.title)
        .environment(\.widgetConfiguration, options)
        .environment(\.showAllRows, ShowAllRowsAction { [sheet = $sheetList] list in sheet.wrappedValue = SheetList(list: list) })
        .onPreferenceChange(AllRowsPreference.self) { offer in allRowsOffer = offer }
        .onPreferenceChange(TitleBadgePreference.self) { badge in titleBadge = badge }
        .onPreferenceChange(TitleSymbolPreference.self) { symbol in titleSymbol = symbol }
        // Current on appear (Now Playing's song), not as of the Mac's last update.
        .onAppear(perform: refreshState)
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshState() } }
        .sheet(item: $sheetList) { item in
            AllRowsSheet(list: item.list, title: item.list.label ?? widget.title, source: source)
                .environment(\.widgetTitle, widget.title)
                .environment(\.widgetConfiguration, options)
                .environment(\.widgetsAreStale, stale)
                .appColour(appColour)
        }
    }

    private func refreshState() {
        guard let node = widget.node(for: size) else { return }
        source.refreshState(for: node)
    }

    private var titleRow: some View {
        HStack(spacing: 7) {
            HStack(spacing: 7) {
                // Level 4: the definition can set the symbol from data (Battery's level).
                if let icon = titleSymbol?.icon ?? BundledIcon.available(widget.image) {
                    // Level 6: a built-in logo (Claude, Antigravity).
                    icon.image
                        .resizable()
                        .scaledToFit()
                        .frame(width: titleIconSize, height: titleIconSize)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: titleSymbol?.name ?? widget.symbol ?? Self.symbol(forWidget: widget.id))
                        .font(.subheadline)
                        .foregroundStyle(titleSymbol?.colour ?? Theme.secondaryLabel)
                        .contentTransition(.symbolEffect(.replace))
                        .accessibilityHidden(true)
                }
                Text(widget.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.label)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let titleBadge {
                TitleRowBadgeView(badge: titleBadge, compact: size == .small)
                    .opacity(stale ? Theme.staleOpacity : 1)
            }
            if let offer = allRowsOffer {
                Button {
                    sheetList = SheetList(list: offer.list)
                } label: {
                    Text("All \(offer.count)", bundle: .module)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(appColour.text)
                        .frame(minHeight: Theme.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                // The button is taller than the title; keep the row's height.
                .padding(.vertical, -12)
                .disabled(stale)
                .accessibilityLabel(String(localized: "All \(offer.count): \(offer.list.label ?? widget.title)", bundle: .module))
            }
        }
    }

    @ViewBuilder
    private func content(_ options: [String: ParamValue]) -> some View {
        switch widget.status {
        case .ready, .fallback:
            if let node = widget.node(for: size)?.applyingConfig(options) {
                NodeView(node: node, source: source)
                    .environment(\.promotesValues, !node.hasPrimaryElement)
            }
        case let .needsUpdate(level):
            Label(String(localized: "Update the iPhone app to show “\(widget.title)” (needs renderer level \(level)).", bundle: .module),
                  systemImage: "arrow.down.app")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryLabel)
        case let .rejected(reason):
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                ThresholdLabel(level: .warning, text: String(localized: "“\(widget.title)” couldn’t be shown", bundle: .module))
                Text(reason).font(.caption).foregroundStyle(Theme.secondaryLabel)
            }
        }
    }

    /// The design's symbol for a widget the Mac sends without one (renderer
    /// level 1 catalogs carry no symbol). Unknown widgets get a neutral one.
    public static func symbol(forWidget id: String) -> String {
        switch id {
        case "cpu.overview": "cpu"
        case "memory.overview": "memorychip"
        case "network.overview": "arrow.up.arrow.down"
        case "disk.overview": "internaldrive"
        case "power.overview": "battery.100percent"
        case "media.controls", "media.apps": "music.note"
        case "audio.output", "audio.outputs": "airplayaudio"
        case "shortcuts.list": "square.3.layers.3d"
        case "automations.macros": "gearshape.2"
        case "developer.tasks": "hammer"
        case "developer.results": "checkmark.seal"
        case "developer.simulators": "iphone"
        case "developer.repos": "arrow.triangle.branch"
        default:
            if id.hasPrefix("apps.") { "square.grid.2x2" }
            else if id.hasPrefix("developer.") { "hammer" }
            else if id.hasPrefix("audio.") { "speaker.wave.2" }
            else if id.hasPrefix("media.") { "music.note" }
            else { "square.grid.2x2" }
        }
    }
}

/// The list a card's "All N" sheet shows.
struct SheetList: Identifiable {
    let list: ListNode
    var id: String { list.bind.id + "|" + (list.label ?? "") }
}
