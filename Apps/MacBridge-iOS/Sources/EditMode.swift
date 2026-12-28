import BridgeDesign
import BridgeProtocol
import CompanionRenderer
import SwiftUI
import UniformTypeIdentifiers

// The parts edit mode adds to a card (S08Edit): the red remove button, the
// resize handle, the dashed outline where a moved or resized card lands,
// and the card for a widget the Mac no longer offers (S08Attention).

/// The red minus at a card's top-left corner; 44 pt to tap, centred on the corner.
struct RemoveWidgetButton: View {
    let title: String
    let remove: () -> Void

    var body: some View {
        Button(role: .destructive, action: remove) {
            Image(systemName: "minus.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Theme.criticalFill)
                .font(.system(size: 26, weight: .semibold))
                .frame(width: Theme.minimumTarget, height: Theme.minimumTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Remove \(title)"))
    }
}

/// The resize handle (ResizeHandle board): an arc in the app colour that
/// follows the card's lower-right corner, on a ring of the page colour so it
/// reads over any card. 48 pt, so it is easy to grab.
struct ResizeHandle: View {
    @Environment(\.appColour) private var appColour

    var body: some View {
        ZStack {
            Self.arc.stroke(Theme.background, style: StrokeStyle(lineWidth: 11, lineCap: .round))
            Self.arc.stroke(appColour.fill, style: StrokeStyle(lineWidth: 6, lineCap: .round))
        }
        .frame(width: 48, height: 48)
        .contentShape(Rectangle())
    }

    /// Concentric with the card's 26 pt corner: the handle's frame sits 6 pt
    /// past the card's corner, so the corner's centre is at (16, 16).
    private static var arc: Path {
        Path { path in
            path.addRelativeArc(center: CGPoint(x: 16, y: 16), radius: 26,
                                startAngle: .degrees(10), delta: .degrees(70))
        }
    }
}

/// Where the card being moved or resized will land (S08Drag, S08Resize).
struct LandingOutline: View {
    @Environment(\.appColour) private var appColour

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        shape
            .fill(appColour.fill.opacity(0.12))
            .overlay { shape.strokeBorder(appColour.fill, style: StrokeStyle(lineWidth: 2, dash: [6, 5])) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }
}

/// A placed widget whose kind this Mac no longer offers: it keeps its place
/// and says why, so nothing disappears without a reason (S08Attention).
struct NeedsAttentionCard: View {
    let macName: String
    let kind: String
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.close) {
            Label {
                Text("Needs attention").font(.headline).foregroundStyle(Theme.label)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            }
            .accessibilityAddTraits(.isHeader)
            Text("\(macName) no longer offers \(Text(kind).bold()). It may come back after a MacBridge update on the Mac.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Remove Widget", role: .destructive, action: remove)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(Theme.critical)
                .frame(minHeight: Theme.minimumTarget)
        }
        .padding(Theme.Spacing.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

extension WidgetSize {
    /// The size as VoiceOver and menus say it.
    var displayName: String {
        switch self {
        case .small: String(localized: "Small")
        case .medium: String(localized: "Medium")
        case .large: String(localized: "Large")
        }
    }
}

// MARK: - Moving before iOS 27

/// Before iOS 27 a card is moved with drag and drop: hold it, drag it over
/// another card and the others make room; dropping saves the order. (iOS 27
/// uses the system's reorder container instead, see `DashboardGrid`.)
@MainActor
struct CardDropDelegate: DropDelegate {
    let target: UUID?
    @Binding var dragging: UUID?
    @Binding var order: [UUID]?
    let commit: () -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, let target, dragging != target, var order,
              let from = order.firstIndex(of: dragging), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(dragging, at: to)
        withAnimation(.snappy) { self.order = order }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        guard dragging != nil else { return false }
        commit()
        return true
    }
}
