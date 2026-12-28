import BridgeDesign
import CompanionHost
import CompanionRenderer
import SwiftUI
import UIKit

/// I4: one template for every pairing problem.
struct ProblemView: View {
    let problem: CompanionController.PairingProblem
    let scanAgain: () -> Void
    var pairOverUSB: () -> Void = {}
    let done: () -> Void

    var body: some View {
        PairingLayout {
            PairingMessage(symbol: problem.symbol,
                           // The only orange icon: the one about safety.
                           symbolColour: problem == .wrongMac ? Theme.warning : nil,
                           title: Text(problem.title),
                           detail: problem.detail.map { Text($0) })
        } buttons: {
            switch problem {
            case .cableLost:
                PrimaryButton(title: "Pair over USB", action: pairOverUSB)
                SecondaryButton(title: "OK", action: done)
            case .addressNotAllowed:
                PrimaryButton(title: "OK", action: done)
            default:
                PrimaryButton(title: "Scan Again", action: scanAgain)
                SecondaryButton(title: "OK", action: done)
            }
        }
    }
}

/// I2 before pairing: Local Network access is off, so the Mac can't be reached.
struct LocalNetworkScreen: View {
    let cancel: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        PairingLayout {
            PairingMessage(symbol: "network.slash",
                           title: Text("MacBridge can’t reach your Mac"),
                           detail: Text("Local Network access is off for MacBridge."))
        } buttons: {
            PrimaryButton(title: "Open Settings") { LocalNetworkBanner.openSettings(openURL) }
            SecondaryButton(title: "Cancel", action: cancel)
        }
    }
}

/// I2 as a message card: on Welcome, and over the dashboard after pairing.
struct LocalNetworkBanner: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.appColour) private var appColour

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.related) {
            Label {
                Text("MacBridge can’t reach your Mac")
            } icon: {
                Image(systemName: "network.slash").foregroundStyle(Theme.warning)
            }
            .font(.headline)
            .foregroundStyle(Theme.label)
            Text("Local Network access is off for MacBridge.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryLabel)
            Button("Open Settings") { Self.openSettings(openURL) }
                .font(.headline)
                .foregroundStyle(appColour.text)
                .frame(minHeight: Theme.minimumTarget)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .bridgeCard()
    }

    static func openSettings(_ openURL: OpenURLAction) {
        Log.ui.info("Open Settings tapped (Local Network)")
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }
}

#Preview("Problem") {
    ProblemView(problem: .wrongMac, scanAgain: {}, done: {})
}

#Preview("Local Network") {
    LocalNetworkScreen(cancel: {})
}
