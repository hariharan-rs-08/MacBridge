import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The MacBridge design system: colour tokens, the people-chosen app colour,
/// type and spacing. Values come from the design canvas (docs/ux/design-spec.md).
///
/// Threshold colours (normal, warning, critical) never change with the app
/// colour, so a tint is never read as a status.
public enum Theme {

    // MARK: Colour tokens (light, dark)

    /// Behind cards.
    public static let background = dynamic(light: 0xF2F2F7, dark: 0x000000)
    /// Widgets and list groups.
    public static let card = dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// Sheets.
    public static let sheet = dynamic(light: 0xF7F7FA, dark: 0x1C1C1E)
    /// Cards inside sheets.
    public static let sheetCard = dynamic(light: 0xFFFFFF, dark: 0x2C2C2E)
    /// Titles and values.
    public static let label = dynamic(light: 0x0B1215, dark: 0xFFFFFF)
    /// Captions, units, old values.
    public static let secondaryLabel = dynamic(light: 0x5C6469, dark: 0xA9B0B4)
    /// Quiet fills: tracks, pressed rows, chips.
    public static let tertiaryFill = dynamic(light: 0x787880, lightAlpha: 0.16, dark: 0x787880, darkAlpha: 0.34)
    /// Hairlines between rows.
    public static let separator = dynamic(light: 0x3C3C43, lightAlpha: 0.2, dark: 0xEBEBF5, darkAlpha: 0.2)

    /// Threshold text and icons.
    public static let normal = dynamic(light: 0x1D7236, dark: 0x5EDC7F)
    public static let warning = dynamic(light: 0x8A4500, dark: 0xFFB54A)
    /// Threshold text, failed, and every destructive action.
    public static let critical = dynamic(light: 0xC4161C, dark: 0xFF7B73)

    /// Threshold fills (bars, rings, dots).
    public static let normalFill = dynamic(light: 0x34C759, dark: 0x30D158)
    public static let warningFill = dynamic(light: 0xFF9500, dark: 0xFF9F0A)
    public static let criticalFill = dynamic(light: 0xD70015, dark: 0xD70015)

    /// Opacity of a value that is no longer live.
    public static let staleOpacity = 0.42

    // MARK: Brand

    /// The launch and splash background ("sky", top of the icon gradient).
    public static let skyTop = Color(hex: 0x1C8FA3)
    public static let skyBottom = Color(hex: 0x083B47)
    public static let water = Color(hex: 0x7FD6DC)

    // MARK: Metrics

    public enum Radius {
        /// Notes and placeholders inside a card or window.
        public static let small: CGFloat = 8
        /// Digits, small tiles.
        public static let tile: CGFloat = 14
        /// Message cards and banners above the dashboard.
        public static let message: CGFloat = 22
        /// Cards.
        public static let card: CGFloat = 26
        /// Sheets.
        public static let sheet: CGFloat = 38
    }

    /// The spacing scale. Use a step by name; a size outside it needs a
    /// reason in the design (docs/ux/design-spec.md).
    public enum Spacing {
        /// 4: a symbol and its text, a title and its line below.
        public static let tight: CGFloat = 4
        /// 6: parts of one control.
        public static let close: CGFloat = 6
        /// 8: related items.
        public static let related: CGFloat = 8
        /// 10: items in a row, buttons in a stack.
        public static let row: CGFloat = 10
        /// 12: groups of items.
        public static let medium: CGFloat = 12
        /// 14: blocks in a card.
        public static let block: CGFloat = 14
        /// 16: screen margin and card padding.
        public static let margin: CGFloat = 16
        /// 24: sections, and the margin of windows and pairing screens.
        public static let section: CGFloat = 24

        /// Between cards on iPhone.
        public static let cardsCompact = medium
        /// Between cards on iPad.
        public static let cardsRegular = margin
    }

    /// Smallest touch target.
    public static let minimumTarget: CGFloat = 44

    // MARK: Helpers

    static func dynamic(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) -> Color {
        #if canImport(UIKit)
        return Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
        #elseif canImport(AppKit)
        return Color(NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(hex: dark, alpha: darkAlpha)
                : NSColor(hex: light, alpha: lightAlpha)
        })
        #endif
    }
}

/// The colour people choose in Settings. It changes buttons, charts, controls
/// and the selected tab. Each has an exact fill and a text tone that stays
/// readable on cards.
public enum AppColour: String, CaseIterable, Identifiable, Sendable {
    case macBridge, black, blue, orange, purple, pink

    public var id: String { rawValue }

    /// The name shown in Settings for the given scheme (Black becomes White in Dark).
    public func name(dark: Bool) -> LocalizedStringResource {
        switch self {
        case .macBridge: .design("MacBridge")
        case .black: dark ? .design("White") : .design("Black")
        case .blue: .design("Blue")
        case .orange: .design("Orange")
        case .purple: .design("Purple")
        case .pink: .design("Pink")
        }
    }

    /// The exact colour, for fills (buttons, chart lines, toggles).
    public var fill: Color {
        switch self {
        case .macBridge: Theme.dynamic(light: 0x0B6E80, dark: 0x7FD6DC)
        case .black: Theme.dynamic(light: 0x000000, dark: 0xFFFFFF)
        case .blue: Theme.dynamic(light: 0x007AFF, dark: 0x0A84FF)
        case .orange: Theme.dynamic(light: 0xFF9500, dark: 0xFF9F0A)
        case .purple: Theme.dynamic(light: 0x9B45CF, dark: 0xBF5AF2)
        case .pink: Theme.dynamic(light: 0xD6338A, dark: 0xFF6FB5)
        }
    }

    /// The tone for links, icons and tinted buttons on cards.
    public var text: Color {
        switch self {
        case .macBridge: Theme.dynamic(light: 0x0B6E80, dark: 0x7FD6DC)
        case .black: Theme.dynamic(light: 0x000000, dark: 0xFFFFFF)
        case .blue: Theme.dynamic(light: 0x0064D2, dark: 0x6BB6FF)
        case .orange: Theme.dynamic(light: 0x9A4D00, dark: 0xFFB03B)
        case .purple: Theme.dynamic(light: 0x8A35B8, dark: 0xDCA6FB)
        case .pink: Theme.dynamic(light: 0xB8226F, dark: 0xFF9CCB)
        }
    }

    /// Label colour on a filled button. Orange, and the light colours in Dark,
    /// need dark text to stay readable.
    public var onFill: Color {
        switch self {
        case .macBridge: Theme.dynamic(light: 0xFFFFFF, dark: 0x06191F)
        case .black: Theme.dynamic(light: 0xFFFFFF, dark: 0x000000)
        case .orange: Theme.dynamic(light: 0x2B1600, dark: 0x2B1600)
        case .blue: Theme.dynamic(light: 0xFFFFFF, dark: 0xFFFFFF)
        case .purple: Theme.dynamic(light: 0xFFFFFF, dark: 0x000000)
        case .pink: Theme.dynamic(light: 0xFFFFFF, dark: 0x2A0016)
        }
    }
}

/// Appearance chosen in Settings.
public enum AppearanceChoice: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    public var id: String { rawValue }
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    public var name: LocalizedStringResource {
        switch self {
        case .system: .design("System Default")
        case .light: .design("Light")
        case .dark: .design("Dark")
        }
    }
}

extension LocalizedStringResource {
    /// A name from this package's string catalog.
    static func design(_ key: String.LocalizationValue) -> LocalizedStringResource {
        LocalizedStringResource(key, bundle: .atURL(Bundle.module.bundleURL))
    }
}

public extension EnvironmentValues {
    /// The app colour chosen in Settings.
    @Entry var appColour: AppColour = .macBridge
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

#if canImport(UIKit)
extension UIColor {
    convenience init(hex: UInt32, alpha: Double) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}
#elseif canImport(AppKit)
extension NSColor {
    convenience init(hex: UInt32, alpha: Double) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }
}
#endif

public extension View {
    /// A MacBridge card: card background, 26 pt corners.
    func bridgeCard(padding: CGFloat = Theme.Spacing.margin) -> some View {
        self.padding(padding)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    /// Applies the app colour as the tint and publishes it in the environment.
    func appColour(_ colour: AppColour) -> some View {
        self.tint(colour.fill).environment(\.appColour, colour)
    }
}
