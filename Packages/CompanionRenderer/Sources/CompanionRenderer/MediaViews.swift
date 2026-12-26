import BridgeProtocol
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// Level 3 pieces, first used by Now Playing (design WMedia, D9Media,
// D11Playing): glass media buttons, a round icon toggle, scrolling text and
// the album cover.

extension EnvironmentValues {
    /// Inside a row that already shares one glass layer.
    @Entry var inGlassGroup = false
}

extension UINode {
    /// A round glass button (a transport key).
    var isGlassButton: Bool {
        if case let .button(button) = self, button.style != nil, button.iconOnly == true { return true }
        return false
    }
}

extension TextStyle {
    /// Text values (level 3): title and artist under the card's header.
    var valueFont: Font {
        switch self {
        case .title: .title2.bold()
        case .headline: .headline
        case .body: .subheadline
        case .caption: .caption
        case .footnote: .footnote
        case .display: .largeTitle.weight(.heavy)
        case .subheadline: .subheadline.weight(.medium)
        }
    }

    var valueColour: Color {
        switch self {
        case .title, .headline, .display, .subheadline: Theme.label
        case .body, .caption, .footnote: Theme.secondaryLabel
        }
    }
}

/// `.glass` on iOS 26; bordered in `tint` before.
struct GlassButtonStyle: ViewModifier {
    let tint: Color

    func body(content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            content.buttonStyle(.glass)
        } else {
            content.buttonStyle(.bordered).tint(tint)
        }
    }
}

/// A text button in a glass capsule (iOS 26); a bordered capsule before.
/// Red text for something that stops (D6).
struct GlassCapsuleButton: View {
    let label: String
    let destructive: Bool
    /// In a list row: smaller, so the row stays 44 pt high.
    let compact: Bool
    let action: () -> Void
    @Environment(\.appColour) private var appColour

    var body: some View {
        let colour = destructive ? Theme.critical : appColour.text
        let text = Text(label)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(colour)
        if #available(iOS 26.0, macOS 26.0, *) {
            Button(role: destructive ? .destructive : nil, action: action) { text }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(compact ? .small : .regular)
        } else {
            Button(role: destructive ? .destructive : nil, action: action) { text }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(compact ? .small : .regular)
                .tint(colour)
        }
    }
}

/// A 44 pt round media button (D9): clear glass, or glass tinted with the
/// app colour for the one main button of a group. Before iOS 26, a plain
/// circle in the same colours.
struct GlassCircleButton: View {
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

    static let side: CGFloat = 44

    var body: some View {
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
struct IconToggle: View {
    let isOn: Bool
    let symbol: String
    let onSymbol: String
    let label: String
    let toggle: () -> Void
    @Environment(\.appColour) private var appColour

    var body: some View {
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
        .accessibilityValue(isOn ? String(localized: "On") : String(localized: "Off"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One line that scrolls sideways when it doesn't fit (a long song name):
/// still for 2 s, then it slides by and starts again. With Reduce Motion it
/// stays still and is truncated.
struct MarqueeText: View {
    let text: String
    let font: Font
    let colour: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0
    @State private var started = Date.now

    static let gap: CGFloat = 32
    static let speed = 30.0       // points a second
    static let pause = 2.0        // seconds still at the start

    private var scrolls: Bool { !reduceMotion && boxWidth > 0 && textWidth > boxWidth + 0.5 }

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(colour)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(scrolls ? 0 : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            .background(alignment: .leading) {
                Text(text).font(font).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .overlay(alignment: .leading) {
                if scrolls {
                    TimelineView(.animation) { context in
                        let offset = Self.offset(after: context.date.timeIntervalSince(started), distance: textWidth + Self.gap)
                        HStack(spacing: Self.gap) {
                            Text(text)
                            Text(text)
                        }
                        .font(font)
                        .foregroundStyle(colour)
                        .lineLimit(1)
                        .fixedSize()
                        .offset(x: -offset)
                    }
                    .frame(width: boxWidth, alignment: .leading)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.04),
                                                 .init(color: .black, location: 0.95), .init(color: .clear, location: 1)],
                                         startPoint: .leading, endPoint: .trailing))
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: text) { started = .now }
    }

    /// How far the text has moved `seconds` after it appeared.
    static func offset(after seconds: TimeInterval, distance: CGFloat) -> CGFloat {
        guard distance > 0 else { return 0 }
        let travel = Double(distance) / speed
        let phase = max(seconds, 0).truncatingRemainder(dividingBy: pause + travel)
        return phase < pause ? 0 : CGFloat((phase - pause) * speed)
    }
}

/// The album cover the agent provides by id (`ArtworkNode`), fetched once
/// per id; the placeholder tile, the same size, when there is none.
struct ArtworkView: View {
    let node: ArtworkNode
    let source: any WidgetDataSource
    var row: Row? = nil
    @State private var loaded: (id: String, image: Image)?

    var body: some View {
        let id = currentText(node.bind, source, row: row) ?? ""
        if node.icon == true {
            iconBody(id)
        } else {
            artworkBody(id)
        }
    }

    /// Level 6: an app icon as macOS draws it; a plain symbol until it arrives.
    private func iconBody(_ id: String) -> some View {
        let side = CGFloat(min(max(node.size ?? 30, ArtworkNode.iconSizeRange.lowerBound), ArtworkNode.iconSizeRange.upperBound))
        return ZStack {
            if !id.isEmpty, let loaded, loaded.id == id {
                loaded.image.resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: node.placeholder)
                    .resizable()
                    .scaledToFit()
                    .padding(side * 0.18)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)      // the row's name says which app
        .task(id: id) { await load(id) }
    }

    private func artworkBody(_ id: String) -> some View {
        let side = CGFloat(min(max(node.size ?? 60, ArtworkNode.sizeRange.lowerBound), ArtworkNode.sizeRange.upperBound))
        return ZStack {
            if !id.isEmpty, let loaded {
                // The previous cover stays until the next one arrives.
                loaded.image.resizable().scaledToFill()
            } else {
                Theme.tertiaryFill
                Image(systemName: node.placeholder)
                    .resizable()
                    .scaledToFit()
                    .frame(width: side * 0.44, height: side * 0.44)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(id: id))
        .accessibilityHidden(id.isEmpty || loaded == nil)
        .task(id: id) { await load(id) }
    }

    private func accessibilityText(id: String) -> String {
        guard let labelBind = node.labelBind, let title = currentText(labelBind, source, row: row), !title.isEmpty else { return node.label }
        return "\(node.label), \(title)"
    }

    private func load(_ id: String) async {
        guard !id.isEmpty else {
            loaded = nil
            return
        }
        guard loaded?.id != id else { return }
        guard let data = await source.artwork(op: node.op, id: id), let image = Self.image(data) else {
            Log.renderer.debug("No album cover for \(id, privacy: .public)")
            loaded = nil     // not the previous song's cover
            return
        }
        loaded = (id, image)
    }

    static func image(_ data: Data) -> Image? {
        #if canImport(UIKit)
        UIImage(data: data).map { Image(uiImage: $0) }
        #elseif canImport(AppKit)
        NSImage(data: data).map { Image(nsImage: $0) }
        #else
        nil
        #endif
    }
}
