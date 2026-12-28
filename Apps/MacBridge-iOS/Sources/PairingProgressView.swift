import BridgeDesign
import CompanionHost
import CompanionRenderer
import SwiftUI
import UIKit

/// I3.
struct PairingProgressView: View {
    let phase: CompanionController.PairingPhase
    /// Over the cable there is no code to compare: confirm on the Mac.
    var overUSB = false
    let cancel: () -> Void

    var body: some View {
        PairingLayout {
            switch phase {
            case let .connecting(name):
                ConnectingContent(macName: name)
            case let .awaitingApproval(name, code, deadline):
                if overUSB {
                    PairingStack {
                        PairingIcon(symbol: "cable.connector")
                        Text("Confirm on your Mac")
                            .font(.title.bold())
                            .foregroundStyle(Theme.label)
                            .padding(.top, Theme.Spacing.row)
                            .accessibilityAddTraits(.isHeader)
                        Text("Choose Allow on \(name). No code is needed over the cable.")
                            .font(.body)
                            .foregroundStyle(Theme.secondaryLabel)
                        Countdown(deadline: deadline)
                    }
                } else {
                    PairingStack {
                        Text("Does your Mac show the same code?")
                            .font(.title.bold())
                            .foregroundStyle(Theme.label)
                            .frame(maxWidth: 320)
                            .accessibilityAddTraits(.isHeader)
                        CodeDigits(code: code)
                            .padding(.top, 26)
                            .padding(.bottom, 20)
                        Text("Approve it on your Mac.")
                            .font(.headline)
                            .foregroundStyle(Theme.label)
                        Countdown(deadline: deadline)
                    }
                }
            }
        } buttons: {
            QuietButton(title: "Cancel", action: cancel)
        }
    }
}

private struct ConnectingContent: View {
    let macName: String
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 76

    var body: some View {
        PairingStack(spacing: Theme.Spacing.margin) {
            HStack(spacing: Theme.Spacing.row) {
                device("desktopcomputer")
                ProgressView()
                device(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
            }
            .accessibilityHidden(true)
            Text("Connecting to \(macName)…")
                .font(.title2.bold())
                .foregroundStyle(Theme.label)
                .padding(.top, Theme.Spacing.block)
        }
    }

    private func device(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42))
            .foregroundStyle(Theme.label)
            .frame(width: size, height: size)
            .background(Theme.tertiaryFill, in: Circle())
    }
}

/// "Waiting… (1:48)" until the Mac's answer or the deadline.
private struct Countdown: View {
    let deadline: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = max(0, Int(deadline.timeIntervalSince(context.date).rounded(.up)))
            let left = Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
            Label {
                Text("Waiting… (\(left))").monospacedDigit()
            } icon: {
                Image(systemName: "clock")
            }
            .font(.body)
            .foregroundStyle(Theme.secondaryLabel)
        }
    }
}

/// The comparison code, 3 + 3 digits in tiles. VoiceOver reads them one by one.
struct CodeDigits: View {
    let code: String
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 42
    @ScaledMetric(relativeTo: .largeTitle) private var tileWidth: CGFloat = 46
    @ScaledMetric(relativeTo: .largeTitle) private var tileHeight: CGFloat = 68

    var body: some View {
        let digits = Array(code)
        let first = Array(digits.prefix(digits.count == 6 ? 3 : digits.count))
        let second = Array(digits.dropFirst(first.count))
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Spacing.margin) {
                group(first)
                if !second.isEmpty { group(second) }
            }
            VStack(spacing: Theme.Spacing.related) {
                group(first)
                if !second.isEmpty { group(second) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([first, second].filter { !$0.isEmpty }
            .map { $0.map(String.init).joined(separator: " ") }
            .joined(separator: ", "))
    }

    private func group(_ digits: [Character]) -> some View {
        HStack(spacing: Theme.Spacing.close) {
            ForEach(Array(digits.enumerated()), id: \.offset) { _, digit in
                Text(String(digit))
                    .font(.system(size: digitSize, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.label)
                    .frame(width: tileWidth, height: tileHeight)
                    .background(Theme.tertiaryFill,
                                in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            }
        }
    }
}

/// S03 Paired: a success haptic, about a second, then the dashboard.
struct PairedView: View {
    let macName: String
    @State private var shown = false
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 96
    @Environment(\.appColour) private var appColour

    var body: some View {
        PairingLayout {
            PairingStack(spacing: Theme.Spacing.margin) {
                Image(systemName: "checkmark.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(appColour.onFill, appColour.fill)
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
                Text("Paired with \(macName)")
                    .font(.title2.bold())
                    .foregroundStyle(Theme.label)
                    .padding(.top, Theme.Spacing.related)
            }
        } buttons: {
            EmptyView()
        }
        .sensoryFeedback(.success, trigger: shown)
        .onAppear { shown = true }
    }
}

#Preview("Connecting") {
    PairingProgressView(phase: .connecting(macName: "Studio Mac"), cancel: {})
}

#Preview("Code") {
    PairingProgressView(phase: .awaitingApproval(macName: "Studio Mac", code: "482913",
                                                 deadline: .now.addingTimeInterval(108)),
                        cancel: {})
}

#Preview("Paired") {
    PairedView(macName: "Studio Mac")
}
