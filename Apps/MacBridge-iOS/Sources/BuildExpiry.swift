import BridgeDesign
import CompanionRenderer
import Foundation
import SwiftUI
import UIKit

/// Development builds stop working when their provisioning profile expires
/// (decision log: installs from Xcode or devicectl). The app warns from 7
/// days before (once a day until 2 days are left, then always), with how to renew.
enum BuildExpiry {
    /// The script that reinstalls (and so renews) the app from the Mac.
    static let script = "scripts/install-ios.sh"

    /// From `embedded.mobileprovision` (a signed plist); nil in the simulator.
    static let date: Date? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8)),
              start.lowerBound < end.upperBound,
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return plist["ExpirationDate"] as? Date
    }()

    static func daysLeft(now: Date = Date()) -> Int? {
        date.map { Int(floor($0.timeIntervalSince(now) / 86_400)) }
    }

    /// The build no longer runs past this point: show `BuildExpiredView`.
    static var hasExpired: Bool {
        guard let date else { return false }
        return date <= Date()
    }

    /// Days left when the banner shows this launch, nil when it doesn't.
    /// From 7 days: the first launch of each day; from 2 days: always.
    @MainActor static let bannerDays: Int? = {
        guard let days = daysLeft(), days >= 0, days <= 7 else { return nil }
        if days <= 2 { return days }
        let defaults = UserDefaults.standard
        let key = "buildExpiry.bannerShownDay"
        let today = Calendar.current.startOfDay(for: Date())
        if let shown = defaults.object(forKey: key) as? Date, Calendar.current.isDate(shown, inSameDayAs: today) {
            return nil
        }
        defaults.set(today, forKey: key)
        Log.ui.info("Build expiry banner shown (\(days, privacy: .public) days left)")
        return days
    }()
}

/// S18 Expiry: a card at the top of the dashboard, with How.
struct BuildExpiryBanner: View {
    var days: Int? = BuildExpiry.bannerDays
    @State private var showingHow = false

    var body: some View {
        if let days {
            HStack(spacing: Theme.Spacing.medium) {
                Image(systemName: "calendar")
                    .font(.title3)
                    .foregroundStyle(Theme.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        if days == 1 {
                            Text("This build stops working in 1 day")
                        } else {
                            Text("This build stops working in \(days) days")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.label)
                    Text("Reinstall it from your Mac to renew.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryLabel)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("How") { showingHow = true }
                    .buttonStyle(.stateCapsule(.tinted))
                    .accessibilityLabel("How to renew")
            }
            .padding(.leading, Theme.Spacing.margin).padding(.trailing, Theme.Spacing.related).padding(.vertical, Theme.Spacing.row)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.message, style: .continuous))
            .accessibilityElement(children: .contain)
            .sheet(isPresented: $showingHow) { RenewBuildSheet() }
        }
    }
}

/// "Renew This Build": three steps, the script with a Copy button.
/// Also used for "Update needed" (no App Store: reinstalling updates the app).
struct RenewBuildSheet: View {
    var title: LocalizedStringKey = "Renew This Build"
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 330

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.margin) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: Theme.minimumTarget, height: Theme.minimumTarget)
                        .background(Theme.tertiaryFill, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.label)
                .accessibilityLabel("Close")
                Spacer()
                Text(title).font(.headline).foregroundStyle(Theme.label).accessibilityAddTraits(.isHeader)
                Spacer()
                Color.clear.frame(width: Theme.minimumTarget, height: 1)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.margin) {
                StepRow(number: 1, text: "Connect this device to your Mac with a cable.")
                StepRow(number: 2, text: "In the MacBridge folder on the Mac, run this script:")
                ScriptLine(showsCopiedText: true)
                    .frame(maxWidth: .infinity)
                    .padding(.top, -6)
                StepRow(number: 3, text: "Open MacBridge here again.")
            }
            .padding(.horizontal, Theme.Spacing.related)
        }
        .padding(.horizontal, Theme.Spacing.margin).padding(.top, 18).padding(.bottom, Theme.Spacing.margin)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        .presentationCornerRadius(Theme.Radius.sheet)
        .presentationBackground(Theme.sheet)
    }

    private struct StepRow: View {
        let number: Int
        let text: LocalizedStringKey
        @Environment(\.appColour) private var colour
        @ScaledMetric(relativeTo: .subheadline) private var badge: CGFloat = 28

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.medium) {
                Text(number, format: .number)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(colour.text)
                    .frame(width: badge, height: badge)
                    .background(colour.fill.opacity(0.12), in: Circle())
                    .accessibilityHidden(true)
                Text(text)
                    .foregroundStyle(Theme.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// `scripts/install-ios.sh` in monospaced text with a Copy button.
struct ScriptLine: View {
    /// After copying, show "Copied" with a tick in place of the button.
    var showsCopiedText = false
    @State private var copied = false
    @Environment(\.appColour) private var colour

    var body: some View {
        HStack(spacing: Theme.Spacing.close) {
            Text(verbatim: BuildExpiry.script)
                .font(.subheadline.monospaced().weight(.medium))
                .foregroundStyle(Theme.label)
                .textSelection(.enabled)
            if copied && showsCopiedText {
                Label("Copied", systemImage: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.normal)
                    .padding(.horizontal, Theme.Spacing.medium)
                    .frame(minHeight: Theme.minimumTarget)
            } else {
                Button(action: copy) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .frame(width: Theme.minimumTarget, height: Theme.minimumTarget)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? Theme.normal : colour.text)
                .accessibilityLabel(copied ? "Copied" : "Copy")
            }
        }
        .padding(.leading, Theme.Spacing.margin).padding(.trailing, Theme.Spacing.tight)
        .background(Theme.tertiaryFill, in: RoundedRectangle(cornerRadius: Theme.Radius.message, style: .continuous))
    }

    private func copy() {
        UIPasteboard.general.string = BuildExpiry.script
        copied = true
        AccessibilityNotification.Announcement(String(localized: "Copied")).post()
        Log.ui.info("Install script name copied")
    }
}

/// S18 Expired: full screen, no way past it. The app entry shows it when
/// `BuildExpiry.hasExpired`.
struct BuildExpiredView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.medium) {
                StateUI.Disc(diameter: 88) {
                    Image(systemName: "calendar").font(.largeTitle).foregroundStyle(Theme.warning)
                }
                Text("This build has expired")
                    .font(.title2.bold())
                    .foregroundStyle(Theme.label)
                    .padding(.top, Theme.Spacing.related)
                    .accessibilityAddTraits(.isHeader)
                Text("Reinstall it from your Mac to keep using MacBridge. Your pairing and dashboards stay on this device.")
                    .foregroundStyle(Theme.secondaryLabel)
                    .frame(maxWidth: 320)
                ScriptLine()
                    .padding(.top, Theme.Spacing.row)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
            .padding(.top, 160)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.card.ignoresSafeArea())
    }
}

#Preview("Expiry banner") {
    VStack {
        BuildExpiryBanner(days: 5)
        Spacer()
    }
    .padding()
    .background(Theme.background)
    .appColour(.macBridge)
}

#Preview("Renew This Build") {
    Color.clear.sheet(isPresented: .constant(true)) { RenewBuildSheet() }
        .appColour(.macBridge)
}

#Preview("Build expired") {
    BuildExpiredView().appColour(.macBridge)
}
