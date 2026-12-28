import SwiftUI
import Testing
@testable import BridgeDesign

/// The text tones stay readable (docs/ux/design-spec.md section 4 and 5):
/// at least 4.5:1 on a card, in both appearances. On the main actor: AppKit
/// colours are resolved there.
@Suite("Contrast")
@MainActor
struct ContrastTests {
    nonisolated static let schemes: [ColorScheme] = [.light, .dark]

    static func luminance(_ colour: Color, _ scheme: ColorScheme) -> Double {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let c = colour.resolve(in: environment)
        return 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue)
    }

    static func ratio(_ a: Color, _ b: Color, _ scheme: ColorScheme) -> Double {
        let (x, y) = (luminance(a, scheme), luminance(b, scheme))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test(arguments: schemes)
    func coloursFollowTheAppearance(_ scheme: ColorScheme) {
        // Guards the tests below: a dynamic colour must resolve per scheme.
        #expect((Self.luminance(Theme.label, scheme) > 0.5) == (scheme == .dark))
    }

    @Test(arguments: schemes)
    func textOnCards(_ scheme: ColorScheme) {
        let tones: [(String, Color)] = [("label", Theme.label), ("secondaryLabel", Theme.secondaryLabel), ("normal", Theme.normal),
                                        ("warning", Theme.warning), ("critical", Theme.critical)]
            + AppColour.allCases.map { ($0.rawValue, $0.text) }
        for (name, tone) in tones {
            for (place, background) in [("card", Theme.card), ("sheetCard", Theme.sheetCard)] {
                #expect(Self.ratio(tone, background, scheme) >= 4.5, "\(name) on \(place)")
            }
        }
    }

    /// Button labels are 17 pt semibold; blue is the lowest (3.6:1 in Dark),
    /// a recorded choice in the design.
    @Test(arguments: schemes)
    func labelsOnFilledButtons(_ scheme: ColorScheme) {
        for colour in AppColour.allCases {
            #expect(Self.ratio(colour.onFill, colour.fill, scheme) >= 3.5, "\(colour.rawValue)")
        }
    }
}
