import BridgeDesign
import BridgeProtocol
import CompanionHost
import CompanionRenderer
import SwiftUI
import UniformTypeIdentifiers

/// One page's widgets (S06), and in Edit (S08) the remove buttons, resize
/// handles, drag to move and tap for options. Below the grid, why the last
/// action failed (S14Fail).
///
/// In Edit a card can be focused with the keyboard or the pointer (P08Edit):
/// arrow keys move it (left and right one place, up and down a row), Shift
/// and arrow keys step through its sizes, Delete removes it, Return opens
/// its options.
struct DashboardGrid: View {
    let page: DashboardPage
    let model: DashboardsModel
    let widgets: LiveWidgets
    let macName: String
    let connected: Bool
    let openOptions: (DashboardWidget) -> Void
    let addWidget: () -> Void
    /// True while a resize handle is held: the page doesn't scroll, so
    /// pulling a card down makes it taller instead of moving the page.
    @Binding var scrollLocked: Bool

    @Environment(\.dashboardLayout) private var layout
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The card whose handle is being dragged.
    @State private var resize: ResizeDrag?
    /// True from the moment a finger is on a handle until it lifts, or the
    /// system cancels the drag (then `onEnded` never runs).
    @GestureState private var holdingHandle = false
    /// Sizes and order just chosen, shown until the model has them.
    @State private var pendingSizes: [UUID: WidgetSize] = [:]
    @State private var pendingOrder: [UUID]?
    /// Before iOS 27: the card being moved and the order while it moves.
    @State private var dragging: UUID?
    @State private var dragOrder: [UUID]?
    @State private var frames = FrameStore()
    @State private var gridWidth: CGFloat = 0
    /// The card the keyboard acts on in Edit.
    @FocusState private var focusedCard: UUID?

    private nonisolated static let space = "dashboard.grid"

    struct ResizeDrag: Equatable {
        let id: UUID
        let start: WidgetSize
        let startFrame: CGRect
        let offered: [WidgetSize]
        var translation: CGSize = .zero
        var live: WidgetSize
    }

    /// Card frames in the grid, read when a resize starts (not observed).
    final class FrameStore {
        var rects: [UUID: CGRect] = [:]
    }

    private var editing: Bool { model.editing }

    /// 2 columns under 600 pt, 4 from 600 pt (the window's width, P20Windows),
    /// 1 at the largest text sizes (S20ActivityAX).
    private var columns: Int {
        if typeSize.isAccessibilitySize { return 1 }
        return layout.columns
    }

    private var spacing: CGFloat { layout.spacing }

    /// The design's card heights (D3): 172 pt (212 from 600 pt), large 340 pt.
    private var metrics: ResizeSnapping.Grid {
        ResizeSnapping.Grid(columns: columns, width: gridWidth, spacing: spacing,
                            rowHeight: layout.rowHeight, largeHeight: 340)
    }

    private var animation: Animation? { reduceMotion ? nil : .snappy }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            if page.widgets.isEmpty {
                emptyPage
            } else {
                grid.environment(\.widgetsAreStale, !connected || widgets.valuesAreStale)
                    // iPhone's 2 columns: list cards take their rows' height (level 8, V12).
                    .environment(\.cardsGrow, columns == 2)
            }
            if let error = widgets.lastActionError {
                ActionFailureLine(text: error)
            }
        }
        .sensoryFeedback(.selection, trigger: resize?.live)
        .onChange(of: holdingHandle) { _, holding in
            scrollLocked = holding
            // A cancelled drag (a call, the app leaving the screen) still settles.
            if !holding, resize != nil { resizeEnded() }
        }
        .onChange(of: page.widgets) { _, _ in
            // The model has the change now (or someone else's).
            pendingSizes = [:]
            pendingOrder = nil
        }
        .onChange(of: editing) { _, editing in
            guard !editing else { return }
            focusedCard = nil
            resize = nil
            scrollLocked = false
            dragging = nil
            dragOrder = nil
        }
    }

    // MARK: - Empty page (S08Empty)

    private var emptyPage: some View {
        ContentUnavailableView {
            Label("Empty page", systemImage: "square.dashed")
        } description: {
            Text("Tap Edit, then Add Widget.")
        } actions: {
            Button("Add Widget", action: addWidget)
                .font(.body.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }

    // MARK: - Grid

    /// The page's widgets in the order shown: while a card is being moved,
    /// or just after, the moving order.
    private var entries: [DashboardWidget] {
        guard let order = dragOrder ?? pendingOrder else { return page.widgets }
        let byID = Dictionary(page.widgets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { byID[$0] } + page.widgets.filter { !order.contains($0.id) }
    }

    /// The size a card is drawn at: the handle's live size, one just chosen,
    /// or the placed size fitted to what the widget offers.
    private func shownSize(_ entry: DashboardWidget, _ widget: ValidatedWidget?) -> WidgetSize {
        if let resize, resize.id == entry.id { return resize.live }
        if let pending = pendingSizes[entry.id] { return pending }
        return widget?.fitting(entry.size) ?? entry.size
    }

    private var layoutSignature: [String] {
        entries.map { "\($0.id)\(shownSize($0, widgets.widget(kind: $0.kind)).rawValue)" }
    }

    private var grid: some View {
        SpanGrid(columns: columns, spacing: spacing,
                 spans: entries.map { metrics.span(of: shownSize($0, widgets.widget(kind: $0.kind))) }) {
            cards
        }
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        .overlay(alignment: .topLeading) { floatingCard }
        .animation(animation, value: layoutSignature)
        .modifier(SystemReorder(enabled: editing && resize == nil) { id, target in move(id, before: target) })
        .modifier(LegacyGridDrop(enabled: editing, dragging: $dragging, order: $dragOrder, commit: commitDrag))
        .defaultFocus($focusedCard, entries.first?.id)
    }

    @ViewBuilder
    private var cards: some View {
        if #available(iOS 27.0, *) {
            ForEach(entries) { cell($0) }
                .reorderable()
        } else {
            ForEach(entries) { cell($0) }
        }
    }

    private func cell(_ entry: DashboardWidget) -> some View {
        let widget = widgets.widget(kind: entry.kind)
        let size = shownSize(entry, widget)
        let title = widget?.title ?? entry.kind
        let lifted = resize?.id == entry.id || dragging == entry.id
        return ZStack {
            if lifted {
                LandingOutline()
            } else {
                card(entry, widget, size)
                    .allowsHitTesting(!editing)
            }
        }
        .frame(minHeight: minHeight(size, entry: entry))
        .contentShape(.rect(cornerRadius: Theme.Radius.card))
        .gesture(TapGesture().onEnded { if let widget, !widget.options.isEmpty { openOptions(entry) } },
                 isEnabled: editing && !(widget?.options.isEmpty ?? true))
        .accessibilityElement(children: editing ? .combine : .contain)
        .accessibilityActions {
            if editing {
                if let widget, !widget.options.isEmpty {
                    Button("Options") { openOptions(entry) }
                }
                Button("Move Earlier") { nudge(entry.id, by: -1) }
                Button("Move Later") { nudge(entry.id, by: 1) }
            }
        }
        // Long press outside editing: Remove Widget, red with its icon (2026-12-26).
        .contextMenu {
            if !editing {
                Button(role: .destructive) {
                    remove(entry.id)
                } label: {
                    Label("Remove Widget", systemImage: "trash")
                }
                .tint(Theme.critical)
            }
        }
        .overlay(alignment: .topLeading) {
            if editing && !lifted {
                RemoveWidgetButton(title: title) { remove(entry.id) }
                    .offset(x: -22, y: -22)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if editing, let widget, widget.sizes.count > 1, dragging != entry.id {
                handle(entry, widget, size, title: title)
                    .offset(x: 6, y: 6)
                    .opacity(resize?.id == entry.id ? 0 : 1)
            }
        }
        .focusable(editing)
        .focused($focusedCard, equals: entry.id)
        .onKeyPress(phases: [.down, .repeat]) { press in
            guard editing, resize == nil, dragging == nil else { return .ignored }
            return keyPressed(press, entry: entry, widget: widget, size: size)
        }
        // `editing`, not `editing && resize == nil`: turning the modifier off
        // swaps the card's view, which cancelled the handle's drag (iOS 18-26).
        .modifier(LegacyCardDrag(id: entry.id, enabled: editing, dragging: $dragging, order: $dragOrder,
                                 entries: { entries.map(\.id) }, commit: commitDrag))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames.rects[entry.id] = $0 }
        .layoutValue(key: Span.self, value: metrics.span(of: size))
    }

    /// The design's heights as a minimum; content can make a card taller.
    /// At the largest text sizes cards are as tall as their content.
    private func minHeight(_ size: WidgetSize, entry: DashboardWidget) -> CGFloat? {
        if typeSize.isAccessibilitySize { return nil }
        var height = metrics.height(of: size)
        if let resize, resize.id == entry.id {
            height += max(0, resize.startFrame.height - metrics.height(of: resize.start))
        }
        return height
    }

    @ViewBuilder
    private func card(_ entry: DashboardWidget, _ widget: ValidatedWidget?, _ size: WidgetSize) -> some View {
        if let widget {
            WidgetCard(widget: widget, placed: entry.resized(to: size), source: widgets)
        } else {
            // Not in this Mac's catalog (removed, or from another Mac): kept, never dropped (4.10).
            NeedsAttentionCard(macName: macName, kind: entry.kind) { remove(entry.id) }
        }
    }

    // MARK: - Resizing (S08Resize, S08ResizeL)

    private func handle(_ entry: DashboardWidget, _ widget: ValidatedWidget, _ size: WidgetSize, title: String) -> some View {
        ResizeHandle()
            // Distance 0: the handle owns the touch from the start, before the
            // page's scroll or the card's move can take it.
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .updating($holdingHandle) { _, holding, _ in holding = true }
                    .onChanged { value in resizeChanged(entry, widget, size, value.translation) }
                    .onEnded { _ in resizeEnded() }
            )
            .accessibilityElement()
            .accessibilityLabel(Text("Resize \(title)"))
            .accessibilityValue(Text(size.displayName))
            .accessibilityAdjustableAction { direction in
                let offset: Int
                switch direction {
                case .increment: offset = 1
                case .decrement: offset = -1
                @unknown default: return
                }
                guard let next = ResizeSnapping.step(from: size, by: offset, offered: widget.sizes) else { return }
                setSize(entry.id, next)
                AccessibilityNotification.Announcement(next.displayName).post()
            }
    }

    private func resizeChanged(_ entry: DashboardWidget, _ widget: ValidatedWidget, _ size: WidgetSize, _ translation: CGSize) {
        if resize?.id != entry.id {
            // A touch that hasn't moved yet isn't a resize: no lift for a tap.
            guard hypot(translation.width, translation.height) >= 4, resize == nil,
                  let frame = frames.rects[entry.id] else { return }
            Log.ui.debug("Resize started")
            resize = ResizeDrag(id: entry.id, start: size, startFrame: frame, offered: widget.sizes, live: size)
        }
        guard var drag = resize else { return }
        drag.translation = translation
        let next = ResizeSnapping.size(for: translation, from: drag.start, startFrame: drag.startFrame.size,
                                       current: drag.live, offered: drag.offered, in: metrics)
        if next != drag.live {
            drag.live = next
            withAnimation(animation) { resize = drag }
        } else {
            resize = drag
        }
    }

    private func resizeEnded() {
        guard let drag = resize else { return }
        withAnimation(animation) { resize = nil }
        guard drag.live != drag.start else {
            Log.ui.info("Resize ended at the same size (\(drag.live.rawValue, privacy: .public))")
            return
        }
        pendingSizes[drag.id] = drag.live
        Log.ui.info("Resize settled on \(drag.live.rawValue, privacy: .public)")
        Task { await model.setSize(drag.id, to: drag.live) }
    }

    private func setSize(_ id: UUID, _ size: WidgetSize) {
        pendingSizes[id] = size
        Task { await model.setSize(id, to: size) }
    }

    /// The card following the finger while its handle is dragged; its slot
    /// in the grid shows the dashed outline of the size it will land on.
    @ViewBuilder
    private var floatingCard: some View {
        if let drag = resize, let entry = page.widgets.first(where: { $0.id == drag.id }),
           let widget = widgets.widget(kind: entry.kind) {
            let size = ResizeSnapping.liveFrame(for: drag.translation, startFrame: drag.startFrame.size, start: drag.start,
                                                offered: drag.offered, in: metrics)
            let x = max(0, min(drag.startFrame.minX, gridWidth - size.width))
            card(entry, widget, drag.live)
                .frame(width: size.width, height: size.height)
                .clipShape(.rect(cornerRadius: Theme.Radius.card, style: .continuous))
                .shadow(color: .black.opacity(0.3), radius: 20, y: 18)
                .overlay(alignment: .bottomTrailing) { ResizeHandle().offset(x: 6, y: 6) }
                .offset(x: x, y: drag.startFrame.minY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Keyboard (P08Edit)

    private func keyPressed(_ press: KeyPress, entry: DashboardWidget, widget: ValidatedWidget?, size: WidgetSize) -> KeyPress.Result {
        let arrows: [KeyEquivalent: Int] = [.leftArrow: -1, .rightArrow: 1, .upArrow: -columns, .downArrow: columns]
        if let offset = arrows[press.key] {
            if press.modifiers.contains(.shift) {
                // Right and up grow the card, left and down shrink it.
                guard let widget, widget.sizes.count > 1 else { return .handled }
                let grow = press.key == .rightArrow || press.key == .upArrow
                if let next = ResizeSnapping.step(from: size, by: grow ? 1 : -1, offered: widget.sizes) {
                    Log.ui.info("Resized with the keyboard to \(next.rawValue, privacy: .public)")
                    setSize(entry.id, next)
                    AccessibilityNotification.Announcement(next.displayName).post()
                }
            } else {
                nudge(entry.id, by: offset)
            }
            return .handled
        }
        switch press.key {
        case .delete, .deleteForward:
            // Focus moves to the next card (or the one before) first.
            let ids = entries.map(\.id)
            if let index = ids.firstIndex(of: entry.id) {
                focusedCard = index + 1 < ids.count ? ids[index + 1] : (index > 0 ? ids[index - 1] : nil)
            }
            remove(entry.id)
            return .handled
        case .return:
            guard let widget, !widget.options.isEmpty else { return .ignored }
            openOptions(entry)
            return .handled
        default:
            return .ignored
        }
    }

    // MARK: - Moving (S08Drag) and removing

    private func remove(_ id: UUID) {
        Log.ui.info("Removing a widget")
        Task { await model.removeWidget(id) }
    }

    /// VoiceOver's Move Earlier / Move Later.
    private func nudge(_ id: UUID, by offset: Int) {
        var order = entries.map(\.id)
        guard let index = order.firstIndex(of: id) else { return }
        let target = min(max(index + offset, 0), order.count - 1)
        guard target != index else { return }
        order.insert(order.remove(at: index), at: target)
        pendingOrder = order
        Task { await model.moveWidget(id, to: target) }
    }

    /// iOS 27's reorder container: `id` goes in front of `target`, or to the end.
    private func move(_ id: UUID, before target: UUID?) {
        var order = entries.map(\.id)
        guard id != target, let from = order.firstIndex(of: id) else { return }
        order.remove(at: from)
        let to = target.flatMap { order.firstIndex(of: $0) } ?? order.count
        order.insert(id, at: to)
        pendingOrder = order
        Log.ui.info("Widget moved by dragging")
        Task { await model.moveWidget(id, before: target) }
    }

    /// Before iOS 27: the drop ends the move; save the order shown.
    private func commitDrag() {
        guard let id = dragging, let order = dragOrder else {
            dragging = nil
            dragOrder = nil
            return
        }
        let index = order.firstIndex(of: id) ?? 0
        pendingOrder = order
        withAnimation(animation) {
            dragging = nil
            dragOrder = nil
        }
        Log.ui.info("Widget moved by dragging")
        Task { await model.moveWidget(id, to: index) }
    }
}

/// iOS 27: the system's drag to reorder for the grid's cards.
private struct SystemReorder: ViewModifier {
    let enabled: Bool
    let move: (UUID, UUID?) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content.reorderContainer(for: DashboardWidget.self, isEnabled: enabled) { difference in
                for source in difference.sources {
                    switch difference.destination.position {
                    case let .before(target): move(source, target)
                    case .end: move(source, nil)
                    }
                }
            }
        } else {
            content
        }
    }
}

/// Before iOS 27: a card can be lifted and dropped on another.
private struct LegacyCardDrag: ViewModifier {
    let id: UUID
    let enabled: Bool
    @Binding var dragging: UUID?
    @Binding var order: [UUID]?
    let entries: () -> [UUID]
    let commit: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content
        } else {
            legacy(content)
        }
    }

    @ViewBuilder
    private func legacy(_ content: Content) -> some View {
        if enabled {
            content
                .onDrag {
                    dragging = id
                    order = entries()
                    return NSItemProvider(object: id.uuidString as NSString)
                }
                .onDrop(of: [.text], delegate: CardDropDelegate(target: id, dragging: $dragging, order: $order, commit: commit))
        } else {
            content
        }
    }
}

/// Before iOS 27: a drop in a gap between cards still ends the move.
private struct LegacyGridDrop: ViewModifier {
    let enabled: Bool
    @Binding var dragging: UUID?
    @Binding var order: [UUID]?
    let commit: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content
        } else {
            legacy(content)
        }
    }

    @ViewBuilder
    private func legacy(_ content: Content) -> some View {
        if enabled {
            content.onDrop(of: [.text], delegate: CardDropDelegate(target: nil, dragging: $dragging, order: $order, commit: commit))
        } else {
            content
        }
    }
}

extension DashboardWidget {
    /// A copy drawn at another size (while resizing, and the options preview).
    func resized(to size: WidgetSize) -> DashboardWidget {
        var copy = self
        copy.size = size
        return copy
    }
}
