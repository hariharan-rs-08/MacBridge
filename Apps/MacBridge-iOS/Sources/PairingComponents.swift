import CompanionRenderer
import SwiftUI
import UIKit

/// A pairing screen: content that scrolls, and the buttons in a bar at the
/// bottom. At accessibility sizes everything scrolls together, left aligned.
struct PairingLayout<Content: View, Buttons: View>: View {
    var background: Color = Theme.card
    /// Centre the content vertically (Welcome sits higher).
    var centred = true
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        content
                        VStack(spacing: 10) { buttons }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 24)
                }
            } else {
                ScrollView {
                    VStack(spacing: 12) { content }
                        .frame(maxWidth: 520)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 24)
                        .padding(.top, centred ? 24 : 72)
                        .padding(.bottom, 24)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(centred ? .center : .top, for: .alignment)
                .pairingBottomBar(background: background) {
                    VStack(spacing: 10) { buttons }
                        .frame(maxWidth: 520)
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .padding(.bottom, 8)
                }
            }
        }
        .background(background.ignoresSafeArea())
    }
}

/// Centred text, or left aligned at accessibility sizes.
struct PairingStack<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let leading = typeSize.isAccessibilitySize
        VStack(alignment: leading ? .leading : .center, spacing: spacing) { content }
            .multilineTextAlignment(leading ? .leading : .center)
            .frame(maxWidth: .infinity, alignment: leading ? .leading : .center)
    }
}

extension View {
    /// `safeAreaBar` on iOS 26 (scroll edge effect), a plain inset before.
    @ViewBuilder
    func pairingBottomBar<Bar: View>(background: Color, @ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom) { bar() }
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { bar().frame(maxWidth: .infinity).background(background) }
        }
    }

    /// The main button's style: Liquid Glass on iOS 26.
    @ViewBuilder
    func prominentButtonStyle() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }
}

/// The main action: filled with the app colour.
struct PrimaryButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.appColour) private var appColour

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(appColour.onFill)
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .prominentButtonStyle()
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(appColour.fill)
    }
}

/// A second action: text in the app colour, no fill.
struct SecondaryButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.appColour) private var appColour

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(appColour.text)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Cancel while waiting: a quiet grey capsule.
struct QuietButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.label)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Theme.tertiaryFill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A symbol in a grey circle, above a pairing message.
struct PairingIcon: View {
    let symbol: String
    var colour: Color?
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 88
    @Environment(\.appColour) private var appColour

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46))
            .foregroundStyle(colour ?? appColour.text)
            .frame(width: size, height: size)
            .background(Theme.tertiaryFill, in: Circle())
            .accessibilityHidden(true)
    }
}

/// One template for the pairing messages (camera, problems, Local Network):
/// a symbol, a title and a line below it.
struct PairingMessage: View {
    let symbol: String
    var symbolColour: Color?
    let title: Text
    var detail: Text?

    var body: some View {
        PairingStack {
            PairingIcon(symbol: symbol, colour: symbolColour)
            title
                .font(.title2.bold())
                .foregroundStyle(Theme.label)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                detail
                    .font(.body)
                    .foregroundStyle(Theme.secondaryLabel)
            }
        }
    }
}

/// The app's mark above "Connect to your Mac".
struct BridgeMarkHero: View {
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 92

    var body: some View {
        Image("BridgeMark")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
            .accessibilityHidden(true)
    }
}

/// "Paste Pairing Link": reads the clipboard when tapped (iOS asks once).
struct PasteLinkButton: View {
    enum Kind { case primary, secondary, glass }
    var kind: Kind = .secondary
    let onLink: (String) -> Void

    var body: some View {
        switch kind {
        case .primary: PrimaryButton(title: "Paste Pairing Link", action: paste)
        case .secondary: SecondaryButton(title: "Paste Pairing Link", action: paste)
        case .glass: GlassCapsuleButton(title: "Paste Pairing Link", action: paste)
        }
    }

    private func paste() {
        let board = UIPasteboard.general
        let text = board.hasURLs ? board.url?.absoluteString : board.hasStrings ? board.string : nil
        if let text {
            Log.ui.info("Pairing link pasted")
            onLink(text)
        } else {
            Log.ui.error("Paste: the clipboard held no pairing link")
            onLink("")                                // shows "That isn't a MacBridge pairing code."
        }
    }
}

/// A capsule over the camera: Liquid Glass on iOS 26, a material before.
struct GlassCapsuleButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, *) {
            Button(action: action) {
                Text(title).font(.body.weight(.medium)).padding(.horizontal, 4).frame(minHeight: 32)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        } else {
            Button(action: action) {
                Text(title)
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

/// The round xmark that closes the scanner.
struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                Button(action: action) {
                    Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 30, height: 30)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
            } else {
                Button(action: action) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: Theme.minimumTarget, height: Theme.minimumTarget)
                        .background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityLabel("Close")
    }
}
