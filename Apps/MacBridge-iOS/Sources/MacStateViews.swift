import BridgeCore
import BridgeDesign
import BridgeProtocol
import CompanionHost
import CompanionRenderer
import LocalAuthentication
import SwiftUI

// MARK: - Shared pieces

/// Buttons and symbol discs shared by the Mac state screens, sheets and lists.
enum StateUI {
    /// Capsule buttons from the design: tinted (app colour at 12%), prominent
    /// (app colour), destructive (red fill), destructive tinted, quiet (grey) and plain.
    struct CapsuleButton: ButtonStyle {
        enum Kind { case tinted, prominent, destructive, destructiveTinted, quiet, plain }
        var kind: Kind
        var fullWidth = false

        func makeBody(configuration: Configuration) -> some View {
            StyledLabel(configuration: configuration, kind: kind, fullWidth: fullWidth)
        }

        private struct StyledLabel: View {
            let configuration: ButtonStyleConfiguration
            let kind: Kind
            let fullWidth: Bool
            @Environment(\.appColour) private var colour
            @Environment(\.isEnabled) private var isEnabled

            var body: some View {
                configuration.label
                    .font(kind == .tinted ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                    .foregroundStyle(foreground)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Theme.Spacing.margin)
                    .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
                    .background(background, in: Capsule())
                    .contentShape(Capsule())
                    .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            }

            private var minHeight: CGFloat {
                switch kind {
                case .tinted: Theme.minimumTarget
                case .prominent, .destructive, .quiet: 52
                case .destructiveTinted, .plain: 48
                }
            }

            private var foreground: Color {
                switch kind {
                case .tinted, .plain: colour.text
                case .prominent: colour.onFill
                case .destructive: .white
                case .destructiveTinted: Theme.critical
                case .quiet: Theme.label
                }
            }

            private var background: Color {
                switch kind {
                case .tinted: colour.fill.opacity(0.12)
                case .prominent: colour.fill
                case .destructive: Theme.criticalFill
                case .destructiveTinted: Theme.criticalFill.opacity(0.09)
                case .quiet: Theme.tertiaryFill
                case .plain: .clear
                }
            }
        }
    }
}

extension ButtonStyle where Self == StateUI.CapsuleButton {
    /// `.buttonStyle(.stateCapsule(.tinted))`.
    static func stateCapsule(_ kind: StateUI.CapsuleButton.Kind, fullWidth: Bool = false) -> StateUI.CapsuleButton {
        StateUI.CapsuleButton(kind: kind, fullWidth: fullWidth)
    }
}

extension StateUI {
    /// A symbol in a grey circle (Mac messages, full-screen states).
    struct Disc<Symbol: View>: View {
        var diameter: CGFloat
        @ViewBuilder var symbol: Symbol
        @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

        var body: some View {
            symbol
                .frame(width: diameter * scale, height: diameter * scale)
                .background(Theme.tertiaryFill, in: Circle())
                .accessibilityHidden(true)
        }
    }

    /// `display` with a slash (SF Symbols has no slashed variant).
    struct SlashedComputer: View {
        var body: some View {
            Image(systemName: "display")
                .overlay {
                    GeometryReader { geometry in
                        Path { path in
                            path.move(to: CGPoint(x: geometry.size.width * 0.08, y: geometry.size.height * 0.02))
                            path.addLine(to: CGPoint(x: geometry.size.width * 0.92, y: geometry.size.height * 0.98))
                        }
                        .stroke(style: StrokeStyle(lineWidth: max(1.5, geometry.size.width / 13), lineCap: .round))
                    }
                }
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Status chip (StatusChip, D5Status)

/// The connection state, in the middle of the navigation bar at rest
/// (S06Activity, NavBar), or at the top of the page at the largest text
/// sizes. An icon and text, no capsule (StatusChip, D5Status).
struct StatusChip: View {
    enum State: CaseIterable {
        case wifi, usb, connecting, waiting, reconnecting, asleep, otherAccount, paused, notConnected, updateNeeded
    }

    let state: State

    init(state: State) { self.state = state }

    /// - Parameter localNetworkDenied: iOS hasn't allowed the local network,
    ///   so the app waits to connect (not "Connecting…").
    init(screen: CompanionController.MacScreen, localNetworkDenied: Bool = false) {
        state = Self.state(screen, localNetworkDenied: localNetworkDenied)
    }

    static func state(_ screen: CompanionController.MacScreen, localNetworkDenied: Bool = false) -> State {
        switch screen {
        case .connected(.usb): .usb
        case .connected: .wifi
        case _ where localNetworkDenied: .waiting
        case .connecting: .connecting
        case .reconnecting, .backgrounded: .reconnecting
        case .unavailable(.sleeping): .asleep
        case .unavailable(.userSwitched): .otherAccount
        case .unavailable(.paused): .paused
        case .unreachable, .identityChanged, .removed: .notConnected
        case .updateNeeded: .updateNeeded
        }
    }

    @ScaledMetric(relativeTo: .subheadline) private var dot: CGFloat = 10
    @Environment(\.appColour) private var appColour

    var body: some View {
        HStack(spacing: 6) {
            icon
            Text(text)
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Theme.label)
        .lineLimit(1)
        .frame(minHeight: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var text: String { Self.text(state) }

    /// The chip's words; also the navigation subtitle once the chip has
    /// scrolled away (largest text sizes).
    static func text(_ state: State) -> String {
        switch state {
        case .wifi: String(localized: "Connected · Wi-Fi")
        case .usb: String(localized: "Connected · USB")
        case .connecting: String(localized: "Connecting…")
        case .waiting: String(localized: "Waiting to connect…")
        case .reconnecting: String(localized: "Reconnecting…")
        case .asleep: String(localized: "Asleep")
        case .otherAccount: String(localized: "Another account")
        case .paused: String(localized: "Sharing paused")
        case .notConnected: String(localized: "Not connected")
        case .updateNeeded: String(localized: "Update needed")
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch state {
        case .wifi, .usb:
            Circle().fill(Theme.normal).frame(width: dot, height: dot)
        case .connecting, .reconnecting:
            ProgressView().controlSize(.small).tint(appColour.fill)
        case .waiting:
            ProgressView().controlSize(.small).tint(Theme.secondaryLabel)
        case .asleep:
            Image(systemName: "moon").foregroundStyle(Theme.secondaryLabel)
        case .otherAccount:
            Image(systemName: "person").foregroundStyle(Theme.secondaryLabel)
        case .paused:
            Image(systemName: "pause.fill").foregroundStyle(Theme.secondaryLabel)
        case .notConnected:
            StateUI.SlashedComputer().foregroundStyle(Theme.warning)
        case .updateNeeded:
            Image(systemName: "arrow.clockwise").foregroundStyle(Theme.warning)
        }
    }
}

/// "Updated now", "Updated 25 s ago", "Updated 12 min ago", beside the chip.
struct UpdatedLine: View {
    let widgets: LiveWidgets

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let age = widgets.secondsSinceUpdate(now: context.date) {
                Self.text(age: age)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.secondaryLabel)
                    .lineLimit(1)
            }
        }
    }

    static func text(age: TimeInterval) -> Text {
        let seconds = max(0, Int(age))
        switch seconds {
        case ..<5: return Text("Updated now")
        case ..<60: return Text("Updated \(seconds) s ago")
        case ..<3600: return Text("Updated \(seconds / 60) min ago")
        default: return Text("Updated \(seconds / 3600) h ago")
        }
    }
}

// MARK: - Mac message (MacMessage, S10, S05)

/// One card above the last values when the Mac can't send live ones.
struct MacMessageCard: View {
    enum Kind: Equatable {
        case asleep, otherAccount, paused, offline
        /// This app is older: versions of this device and of the Mac.
        case updateApp(device: String, mac: String?)
        /// The Mac is older.
        case updateMac(mac: String?, device: String)
        /// The versions don't overlap and it isn't known which is older.
        case updateUnknown
        /// Local Network access was turned off after pairing.
        case localNetworkDenied
    }

    let kind: Kind
    let macName: String
    /// Try Again, Update or Open Settings; the other cases have no button.
    var action: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            StateUI.Disc(diameter: 40) {
                symbol.font(.body.weight(.medium)).foregroundStyle(symbolColour)
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.label)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryLabel)
                if let buttonTitle {
                    Button(buttonTitle, action: action)
                        .buttonStyle(.stateCapsule(.tinted))
                        .padding(.top, Theme.Spacing.related)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .bridgeCard()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var symbol: some View {
        switch kind {
        case .asleep: Image(systemName: "moon.zzz")
        case .otherAccount: Image(systemName: "person.2")
        case .paused: Image(systemName: "pause.circle")
        case .offline, .localNetworkDenied: Image(systemName: "wifi.exclamationmark")
        case .updateApp, .updateMac, .updateUnknown: Image(systemName: "arrow.triangle.2.circlepath")
        }
    }

    private var symbolColour: Color {
        switch kind {
        case .asleep, .otherAccount, .paused: Theme.secondaryLabel
        default: Theme.warning
        }
    }

    private var title: String {
        switch kind {
        case .asleep: String(localized: "\(macName) is asleep")
        case .otherAccount: String(localized: "\(macName) is being used by another account")
        case .paused: String(localized: "Sharing is paused on \(macName)")
        case .offline: String(localized: "Can’t reach \(macName)")
        case .updateApp, .updateMac, .updateUnknown: String(localized: "Update needed")
        case .localNetworkDenied: String(localized: "MacBridge can’t reach your Mac")
        }
    }

    private var message: String {
        switch kind {
        case .asleep:
            String(localized: "MacBridge can’t wake it; it reconnects when the Mac wakes.")
        case .otherAccount:
            String(localized: "Values return when you switch back to your account on the Mac.")
        case .paused:
            String(localized: "Resume it from the MacBridge menu on the Mac.")
        case .offline:
            String(localized: "Is it on and on the same network? If it moved to a new network, choose Share on This Network in its menu bar.")
        case let .updateApp(device, mac?):
            String(localized: "Update this app. This device has version \(device) and \(macName) has \(mac).")
        case let .updateApp(device, nil):
            String(localized: "Update this app. This device has version \(device) and \(macName) has a newer one.")
        case let .updateMac(mac?, device):
            String(localized: "Update MacBridge on your Mac. \(macName) has version \(mac) and this device has \(device).")
        case let .updateMac(nil, device):
            String(localized: "Update MacBridge on your Mac. This device has version \(device) and \(macName) has an older one.")
        case .updateUnknown:
            String(localized: "MacBridge on this device and on \(macName) can’t talk to each other. Update the older one.")
        case .localNetworkDenied:
            String(localized: "Local Network access is off for MacBridge.")
        }
    }

    private var buttonTitle: LocalizedStringKey? {
        switch kind {
        case .offline: "Try Again"
        case .updateApp: "Update"
        case .localNetworkDenied: "Open Settings"
        default: nil
        }
    }
}

// MARK: - Notices (S09)

/// A dashboard notice: pushes the page down, stays until OK.
struct NoticeCard: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.secondaryLabel)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.label)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("OK", action: dismiss)
                .buttonStyle(.stateCapsule(.tinted))
        }
        .padding(.leading, Theme.Spacing.margin).padding([.trailing, .vertical], Theme.Spacing.related)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.message, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var symbol: String {
        if text.contains("another device") { return "arrow.triangle.2.circlepath" }
        if text.contains("Connect to the Mac") { return "desktopcomputer" }
        if text.contains("isn’t") || text.contains("isn't") { return "exclamationmark.triangle" }
        return "info.circle"
    }
}

// MARK: - Failure reason (S14Fail)

/// Why the last action failed; stays until the next action.
struct ActionFailureLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.related) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.critical)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(Theme.label)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .padding(.horizontal, Theme.Spacing.close)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Identity changed (S11)

struct IdentityChangedView: View {
    let macName: String
    let pairAgain: () -> Void
    let remove: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.block) {
                HStack(spacing: Theme.Spacing.medium) {
                    StateUI.Disc(diameter: 72) {
                        Image(systemName: "display").font(.title).foregroundStyle(Theme.secondaryLabel)
                    }
                    StateUI.Disc(diameter: 40) {
                        Image(systemName: "questionmark").font(.body.weight(.semibold)).foregroundStyle(Theme.warning)
                    }
                    StateUI.Disc(diameter: 72) {
                        Image(systemName: "display").font(.title).foregroundStyle(Theme.label)
                    }
                }
                Text("\(macName)’s identity has changed")
                    .font(.title.bold())
                    .foregroundStyle(Theme.label)
                    .padding(.top, 18)
                    .accessibilityAddTraits(.isHeader)
                Text("This happens after MacBridge is reinstalled or moved to a new Mac. It can also mean another computer is pretending to be your Mac.")
                    .foregroundStyle(Theme.secondaryLabel)
                Text("To keep using it, pair again from the Mac.")
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.label)
                    .padding(.top, Theme.Spacing.close)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
            .padding(.top, 80)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Theme.Spacing.row) {
                Button("Pair Again", action: pairAgain)
                    .buttonStyle(.stateCapsule(.prominent, fullWidth: true))
                Button("Remove This Mac", role: .destructive, action: remove)
                    .buttonStyle(.stateCapsule(.destructiveTinted, fullWidth: true))
            }
            .padding(.horizontal, Theme.Spacing.section).padding(.bottom, Theme.Spacing.margin)
            .frame(maxWidth: 520)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

// MARK: - Removed (S12)

struct RemovedView: View {
    let macName: String
    let pairAgain: () -> Void
    let ok: () -> Void

    var body: some View {
        ContentUnavailableView {
            VStack(spacing: Theme.Spacing.medium) {
                StateUI.Disc(diameter: 88) {
                    StateUI.SlashedComputer().font(.largeTitle).foregroundStyle(Theme.secondaryLabel)
                }
                Text("\(macName) removed this device")
                    .font(.title2.bold())
                    .foregroundStyle(Theme.label)
                    .padding(.top, Theme.Spacing.related)
            }
        } description: {
            Text("To connect again, pair from the Mac.")
                .font(.body)
                .foregroundStyle(Theme.secondaryLabel)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Theme.Spacing.row) {
                Button("Pair Again", action: pairAgain)
                    .buttonStyle(.stateCapsule(.prominent, fullWidth: true))
                Button("OK", action: ok)
                    .buttonStyle(.stateCapsule(.plain, fullWidth: true))
            }
            .padding(.horizontal, Theme.Spacing.section).padding(.bottom, Theme.Spacing.margin)
            .frame(maxWidth: 520)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

// MARK: - Confirm (S13)

/// A high-impact action needs the device owner (docs 6.7): the red button
/// says what it does, then Face ID, Touch ID or the passcode.
struct ConfirmActionSheet: View {
    let request: LiveWidgets.ConfirmationRequest
    let macName: String
    let widgets: LiveWidgets
    @State private var failed = false
    @State private var height: CGFloat = 360

    var body: some View {
        VStack(spacing: Theme.Spacing.medium) {
            VStack(spacing: Theme.Spacing.row) {
                StateUI.Disc(diameter: 60) {
                    Image(systemName: symbol).font(.title2).foregroundStyle(Theme.secondaryLabel)
                }
                Text(request.title)
                    .font(.title2.bold())
                    .foregroundStyle(Theme.label)
                    .padding(.top, Theme.Spacing.tight)
                    .accessibilityAddTraits(.isHeader)
                Text(request.body.isEmpty ? String(localized: "This happens on \(macName).") : request.body)
                    .foregroundStyle(Theme.secondaryLabel)
                if failed {
                    Text("Not confirmed.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.critical)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.top, Theme.Spacing.block)
            VStack(spacing: Theme.Spacing.row) {
                Button(role: request.isDestructive ? .destructive : nil) {
                    Task { await confirm() }
                } label: {
                    Label(request.buttonTitle, systemImage: "faceid")
                }
                .buttonStyle(.stateCapsule(request.isDestructive ? .destructive : .prominent, fullWidth: true))
                Button("Cancel", role: .cancel) { widgets.cancelConfirmation() }
                    .buttonStyle(.stateCapsule(.quiet, fullWidth: true))
            }
            .padding(.top, Theme.Spacing.medium)
        }
        .padding(.horizontal, Theme.Spacing.margin).padding(.top, 18).padding(.bottom, Theme.Spacing.margin)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        .presentationCornerRadius(Theme.Radius.sheet)
        .presentationBackground(Theme.sheet)
    }

    private var symbol: String {
        switch request.action.op {
        case "processes.quit": "xmark.app"
        case let op where op.hasPrefix("servers."): "server.rack"
        case let op where op.hasPrefix("bluetooth."): "dot.radiowaves.left.and.right"
        case let op where op.hasPrefix("power.") || op.hasPrefix("system."): "power"
        default: "exclamationmark.triangle"
        }
    }

    /// Face ID, Touch ID or the passcode (LocalAuthentication), after the red button.
    private func confirm() async {
        let context = LAContext()
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: request.title) {
                Log.ui.info("Device owner confirmed \(request.action.op, privacy: .public)")
                widgets.confirm()
            }
        } catch {
            Log.ui.error("Device owner authentication failed: \(String(describing: error), privacy: .public)")
            // No passcode set at all: the sheet itself is the confirmation.
            if (error as? LAError)?.code == .passcodeNotSet { widgets.confirm() } else { failed = true }
        }
    }
}

// MARK: - Previews

#Preview("Status chips") {
    VStack(alignment: .leading, spacing: Theme.Spacing.row) {
        ForEach(StatusChip.State.allCases, id: \.self) { StatusChip(state: $0) }
    }
    .padding()
    .background(Theme.background)
}

#Preview("Mac messages") {
    ScrollView {
        VStack(spacing: Theme.Spacing.block) {
            MacMessageCard(kind: .asleep, macName: "Studio Mac")
            MacMessageCard(kind: .otherAccount, macName: "Studio Mac")
            MacMessageCard(kind: .paused, macName: "Studio Mac")
            MacMessageCard(kind: .offline, macName: "Studio Mac")
            MacMessageCard(kind: .updateApp(device: "1.4", mac: "2.0"), macName: "Studio Mac")
            MacMessageCard(kind: .updateMac(mac: "1.4", device: "2.0"), macName: "Studio Mac")
            MacMessageCard(kind: .localNetworkDenied, macName: "Studio Mac")
            NoticeCard(text: "This dashboard was changed on another device. The newer version is shown.") {}
            ActionFailureLine(text: "Couldn’t quit Xcode. It has unsaved changes and is waiting for an answer on Studio Mac.")
        }
        .padding()
    }
    .background(Theme.background)
    .appColour(.macBridge)
}

#Preview("Identity changed") {
    IdentityChangedView(macName: "Studio Mac", pairAgain: {}, remove: {})
        .appColour(.macBridge)
}

#Preview("Removed") {
    RemovedView(macName: "Studio Mac", pairAgain: {}, ok: {})
        .appColour(.macBridge)
}
