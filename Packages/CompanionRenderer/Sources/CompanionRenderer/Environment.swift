import BridgeDesign
import BridgeProtocol
import SwiftUI

public extension EnvironmentValues {
    /// True while the dashboard shows values that are no longer live
    /// (reconnecting, or no snapshot for a while). Cards fade their values to
    /// `Theme.staleOpacity`, keep titles at full strength, disable controls,
    /// and VoiceOver adds "old value" (design S07). The app sets it.
    @Entry var widgetsAreStale: Bool = false
    /// Cards are as tall as their content here (the iPhone's 2 columns), so
    /// a list shows up to its `growLimit` rows (level 8). The app sets it.
    @Entry var cardsGrow: Bool = false
}

extension EnvironmentValues {
    /// The card's title, so a primary value doesn't repeat it ("Battery 82%").
    @Entry var widgetTitle: String = ""
    /// The widget's root has no gauge, bar or list, so its labelled values
    /// are its primary values (Network: Down and Up).
    @Entry var promotesValues: Bool = false
    /// How a value or badge is drawn inside a list row.
    @Entry var rowRole: RowRole = .none
    /// Level 6: inside a centred stack: text centred, up to 3 lines.
    @Entry var centredText: Bool = false
}

/// Inside a list row: the first value is the row's title and the badges after
/// it are its caption (Xcode / Running).
enum RowRole: Sendable {
    case none, title, caption
}

extension EnvironmentValues {
    /// The placed widget's option values (level 2), for thresholds with a
    /// `configKey`. `WidgetCard` sets it.
    @Entry var widgetConfiguration: [String: ParamValue] = [:]
    /// Inside a choice list (`ListNode.rowAction` with `pinned`): this row is
    /// the selected one (its symbol tile fills with the app colour).
    @Entry var rowIsSelected: Bool = false
    /// Replaces a row's caption, in the critical colour ("Couldn’t switch. Is it on?").
    @Entry var rowFailureText: String? = nil
    /// Opens a list's rows in a sheet; `WidgetCard` provides it.
    @Entry var showAllRows: ShowAllRowsAction? = nil
}

/// Opens every row of a list in a sheet (`ListNode.showsAll`).
struct ShowAllRowsAction: Sendable {
    let perform: @MainActor @Sendable (ListNode) -> Void
    @MainActor func callAsFunction(_ list: ListNode) { perform(list) }
}

extension EnvironmentValues {
    /// Level 8: inside a row-details sheet, buttons are full width and 52 pt high.
    @Entry var detailButtons: Bool = false
    /// Level 8: the row field VoiceOver reads for a row's text (`ListNode.spokenField`).
    @Entry var rowSpokenField: String? = nil
    /// Level 8: opens the current row's details (`ListNode.details`).
    @Entry var openRowDetails: OpenRowDetailsAction? = nil
}

/// Opens one row's details sheet.
struct OpenRowDetailsAction: Sendable {
    let perform: @MainActor @Sendable (Row) -> Void
    @MainActor func callAsFunction(_ row: Row) { perform(row) }
}
