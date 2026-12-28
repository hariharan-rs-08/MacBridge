import BridgeDesign
import CompanionRenderer
import SwiftUI

/// I1.
struct WelcomeView: View {
    let nearby: [String]
    /// A Mac on the USB cable that offers pairing (docs 7.4).
    var macOnCable: String?
    var localNetworkDenied = false
    let scan: () -> Void
    let paste: (String) -> Void
    var pairOverUSB: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        PairingLayout(background: macOnCable == nil ? Theme.card : Theme.background, centred: false) {
            PairingStack {
                BridgeMarkHero()
                Text("Connect to your Mac")
                    .font(.title.bold())
                    .foregroundStyle(Theme.label)
                    .padding(.top, Theme.Spacing.block)
                    .accessibilityAddTraits(.isHeader)
                Text("On your Mac, open the MacBridge menu and choose Pair a Device. Then scan the code.")
                    .font(.body)
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(maxWidth: 312)
            }
            if let macOnCable {
                CableCard(macName: macOnCable, pair: pairOverUSB)
                    .padding(.top, 18)
            }
            if localNetworkDenied {
                LocalNetworkBanner()
                    .padding(.top, 18)
            }
            if typeSize.isAccessibilitySize, macOnCable == nil, !nearby.isEmpty {
                seenNearby
            }
        } buttons: {
            if !typeSize.isAccessibilitySize, macOnCable == nil, !nearby.isEmpty {
                seenNearby.padding(.bottom, Theme.Spacing.row)
            }
            PrimaryButton(title: "Scan Code", action: scan)
            PasteLinkButton(onLink: paste)
        }
    }

    /// Information, not a button.
    private var seenNearby: some View {
        Label {
            Text("Seen nearby: \(nearby.formatted(.list(type: .and)))")
        } icon: {
            Image(systemName: "desktopcomputer")
        }
        .font(.subheadline)
        .foregroundStyle(Theme.secondaryLabel)
        .frame(maxWidth: .infinity, alignment: typeSize.isAccessibilitySize ? .leading : .center)
    }
}

/// S01 with a cable: pair without a code. Scan Code stays the main button,
/// because the cable may belong to another Mac.
struct CableCard: View {
    let macName: String
    let pair: () -> Void
    @Environment(\.appColour) private var appColour
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.block) {
            HStack(alignment: .top, spacing: Theme.Spacing.medium) {
                Image(systemName: "cable.connector")
                    .font(.title3)
                    .foregroundStyle(appColour.text)
                    .frame(width: iconSize, height: iconSize)
                    .background(Theme.tertiaryFill, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(Text(macName).fontWeight(.semibold)) is connected by cable")
                        .font(.body)
                        .foregroundStyle(Theme.label)
                    Text("Pair without a code. You’ll confirm on the Mac.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            Button(action: pair) {
                Text("Pair over USB")
                    .font(.headline)
                    .foregroundStyle(appColour.text)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(appColour.fill)
            .accessibilityIdentifier("pairOverUSB")
        }
        .bridgeCard()
    }
}

#Preview("Welcome") {
    WelcomeView(nearby: ["Studio Mac"], scan: {}, paste: { _ in })
}

#Preview("Welcome, cable") {
    WelcomeView(nearby: ["Studio Mac"], macOnCable: "Studio Mac", scan: {}, paste: { _ in })
}

#Preview("Welcome, AX5") {
    WelcomeView(nearby: ["Studio Mac"], scan: {}, paste: { _ in })
        .dynamicTypeSize(.accessibility5)
}
