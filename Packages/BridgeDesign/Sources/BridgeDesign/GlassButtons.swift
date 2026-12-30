import SwiftUI

// Liquid Glass buttons (iOS 26, macOS 26) with a plain look before.

/// `.glass` on iOS 26; bordered in `tint` before.
public struct GlassButtonStyle: ViewModifier {
    private let tint: Color

    public init(tint: Color) { self.tint = tint }

    public func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered).tint(tint)
        }
    }
}

/// A text button in a glass capsule (iOS 26). Before, a bordered capsule, or
/// a material one over the camera.
public struct GlassCapsuleButton: View {
    public enum Placement: Sendable {
        /// On a card.
        case card
        /// In a list row: smaller, so the row stays 44 pt high.
        case row
        /// Over the camera: larger, in the system's own colour.
        case overlay
        /// Under a sheet's details: as wide as its share of the row, 52 pt high (V16Details).
        case sheet
    }

    private var size: ControlSize {
        switch placement {
        case .row: .small
        case .sheet: .large
        case .card, .overlay: .regular
        }
    }

    private let label: Text
    private let placement: Placement
    private let destructive: Bool
    private let action: () -> Void
    @Environment(\.appColour) private var appColour

    /// - Parameter destructive: red text, for something that stops (D6).
    public init(_ label: Text, placement: Placement = .card, destructive: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.placement = placement
        self.destructive = destructive
        self.action = action
    }

    public var body: some View {
        if placement == .overlay { overlay } else { tinted }
    }

    @ViewBuilder
    private var tinted: some View {
        let colour = destructive ? Theme.critical : appColour.text
        let button = Button(role: destructive ? .destructive : nil, action: action) {
            Group {
                if placement == .sheet {
                    label.font(.body.weight(.semibold)).lineLimit(1).frame(maxWidth: .infinity, minHeight: 30)
                } else {
                    label.font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                }
            }
            .foregroundStyle(colour)
        }
        if #available(iOS 26.0, macOS 26.0, *) {
            button.buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(size)
        } else {
            button.buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(size)
                .tint(colour)
        }
    }

    @ViewBuilder
    private var overlay: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            Button(action: action) {
                label.font(.body.weight(.medium)).padding(.horizontal, Theme.Spacing.tight).frame(minHeight: 32)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        } else {
            Button(action: action) {
                label
                    .font(.body.weight(.medium))
                    .padding(.horizontal, 17)
                    .frame(minHeight: Theme.minimumTarget)
                    .background(.regularMaterial, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

/// A 44 pt round media button (D9): clear glass, or glass tinted with the
/// app colour for the one main button of a group. Before iOS 26, a plain
/// circle in the same colours.
public struct GlassCircleButton: View {
    let symbol: String
    let label: String
    let prominent: Bool
    /// Shown at 38% (Previous and Next with no song).
    let dimmed: Bool
    /// Red: something that stops or closes (D6).
    var destructive = false
    /// 44 pt; smaller in a list row so the row stays 44 pt high.
    var side: CGFloat = Self.side
    let action: () -> Void
    @Environment(\.appColour) private var appColour

    public static let side: CGFloat = 44

    public init(symbol: String, label: String, prominent: Bool, dimmed: Bool, destructive: Bool = false,
                side: CGFloat = GlassCircleButton.side, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.prominent = prominent
        self.dimmed = dimmed
        self.destructive = destructive
        self.side = side
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: side < Self.side ? 13 : 15, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(prominent ? appColour.onFill : destructive ? Theme.critical : Theme.label)
                .frame(width: side, height: side)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(GlassCircle(prominent: prominent, tint: appColour.fill))
        .opacity(dimmed ? 0.38 : 1)
        .accessibilityLabel(label)
    }
}

private struct GlassCircle: ViewModifier {
    let prominent: Bool
    let tint: Color

    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.glassEffect(prominent ? .regular.tint(tint).interactive() : .regular.interactive(), in: .circle)
        } else {
            content.background(Circle().fill(prominent ? tint : Theme.tertiaryFill))
        }
    }
}

/// A round 44 pt on/off button (Now Playing's Mute): the plain symbol on
/// clear glass when off, the "on" symbol on glass tinted with the app colour when on.
public struct IconToggle: View {
    let isOn: Bool
    let symbol: String
    let onSymbol: String
    let label: String
    let toggle: () -> Void
    @Environment(\.appColour) private var appColour

    public init(isOn: Bool, symbol: String, onSymbol: String, label: String, toggle: @escaping () -> Void) {
        self.isOn = isOn
        self.symbol = symbol
        self.onSymbol = onSymbol
        self.label = label
        self.toggle = toggle
    }

    public var body: some View {
        Button(action: toggle) {
            Image(systemName: isOn ? onSymbol : symbol)
                .font(.system(size: 14, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn ? appColour.onFill : Theme.label)
                .frame(width: GlassCircleButton.side, height: GlassCircleButton.side)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        // Glass like the other buttons; tinted with the app colour when on.
        .modifier(GlassCircle(prominent: isOn, tint: appColour.fill))
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? String(localized: "On", bundle: .module) : String(localized: "Off", bundle: .module))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
