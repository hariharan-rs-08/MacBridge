import BridgeCore
import CompanionHost
import CompanionRenderer
import SwiftUI
import UIKit

struct RootView: View {
    let controller: CompanionController
    /// `-demo` screenshots ignore `macbridge://` so the sample screen stays put.
    var acceptsExternalLinks = true
    @State private var scanning = false
    @State private var showingSettings = false
    @State private var showingAutomations = false
    @State private var showingAlerts = false
    /// The pairing in progress started from "Pair over USB" (no code to compare).
    @State private var pairingOverUSB = false
    /// Cancel was tapped, so leaving pairing for the Mac's screen isn't a new pairing.
    @State private var cancelledPairing = false
    /// The Mac just paired with: the Paired screen shows for about a second.
    @State private var justPaired: String?
    /// Settings › Appearance (S17): kept on this device, applied at once.
    @AppStorage(AppearanceKeys.appearance) private var appearance: AppearanceChoice = .system
    @AppStorage(AppearanceKeys.appColour) private var appColourChoice: AppColour = .macBridge

    var body: some View {
        presented
            .appColour(appColourChoice)
            .preferredColorScheme(appearance.colorScheme)
    }

    /// The current screen with its covers and sheets.
    private var presented: some View {
        root
        .fullScreenCover(isPresented: $scanning) {
            ScanCover { text in
                Log.ui.info("Pairing code received from the scanner or paste (\(text.count, privacy: .public) characters)")
                scanning = false
                pairingOverUSB = false
                controller.handleScanned(text)
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(controller: controller)
        }
        .sheet(isPresented: $showingAutomations) { AutomationsScreen(model: controller.automations) }
        .sheet(isPresented: $showingAlerts) { AlertsScreen(model: controller.automations) }
        .onAppear { controller.automations.onNewAlert = { LocalAlerts.show($0) } }
        .onChange(of: controller.screen) { old, new in
            guard case let .pairing(phase) = old else { return }
            defer { cancelledPairing = false }
            guard case .mac = new, !cancelledPairing else { return }
            showPaired(controller.mac?.agentName ?? phase.macName)
        }
        .onOpenURL { url in
            guard acceptsExternalLinks else {
                Log.app.info("Ignored an opened URL (demo mode)")
                return
            }
            Log.app.info("Opened URL with scheme \(url.scheme ?? "none", privacy: .public)")
            pairingOverUSB = false
            controller.open(url)
        }
    }

    /// The paired Mac's screen has a tab per dashboard page, each with its own
    /// navigation bar; the other screens share one navigation stack.
    @ViewBuilder
    private var root: some View {
        if let justPaired {
            PairedView(macName: justPaired)
                .transition(.opacity)
        } else if case let .mac(screen) = controller.screen {
            MacView(controller: controller, screen: screen, more: more) { scanning = true }
        } else {
            NavigationStack { content }
        }
    }

    private var more: MoreActions {
        MoreActions(automations: { showingAutomations = true },
                    alerts: { showingAlerts = true },
                    settings: { showingSettings = true })
    }

    @ViewBuilder
    private var content: some View {
        switch controller.screen {
        case .welcome:
            WelcomeView(nearby: controller.nearby.map(\.name), macOnCable: controller.macOnCable?.name,
                        localNetworkDenied: controller.localNetworkDenied,
                        scan: { scanning = true },
                        paste: { pairingOverUSB = false; controller.handleScanned($0) },
                        pairOverUSB: pairOverUSB)
        case .pairing where controller.localNetworkDenied && !pairingOverUSB:
            LocalNetworkScreen(cancel: cancelPairing)
        case let .pairing(phase):
            PairingProgressView(phase: phase, overUSB: pairingOverUSB, cancel: cancelPairing)
        case let .pairingProblem(problem):
            ProblemView(problem: problem) {
                controller.dismissProblem()
                scanning = true
            } pairOverUSB: {
                controller.dismissProblem()
                pairOverUSB()
            } done: {
                controller.dismissProblem()
            }
        case .mac:
            EmptyView()                               // shown by `root`
        }
    }

    private func pairOverUSB() {
        Log.ui.info("Pair over USB tapped")
        pairingOverUSB = true
        controller.pairOverUSB()
    }

    private func cancelPairing() {
        cancelledPairing = true
        controller.cancelPairing()
    }

    /// S03 Paired: about a second, then the dashboard.
    private func showPaired(_ name: String) {
        Log.ui.info("Paired: showing the confirmation before the dashboard")
        justPaired = name
        Task {
            try? await Task.sleep(for: .seconds(1))
            withAnimation(.easeOut(duration: 0.25)) { justPaired = nil }
        }
    }
}

private extension CompanionController.PairingPhase {
    var macName: String {
        switch self {
        case let .connecting(name), let .awaitingApproval(name, _, _): name
        }
    }
}

// MARK: - Shared pieces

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

// MARK: - Paste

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

// MARK: - S01 Welcome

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
                    .padding(.top, 14)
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
                seenNearby.padding(.bottom, 10)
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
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

// MARK: - S02 Scanner

/// The camera, full screen, with the paste route always there.
struct ScanCover: View {
    let found: (String) -> Void
    @State private var cameraProblem: String?
    @State private var foundCode: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if cameraProblem != nil {
                NoCameraView(paste: found) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else {
                scanner
            }
        }
        .overlay(alignment: .topLeading) {
            CloseButton { dismiss() }
                .padding(.leading, Theme.Spacing.margin)
                .padding(.top, 4)
        }
    }

    private var scanner: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            QRScannerView(onCode: codeRead) { problem in
                Log.ui.error("Scanner unavailable: \(problem, privacy: .public)")
                cameraProblem = problem
            }
            .ignoresSafeArea()
            AimFrame()
                .stroke(foundCode == nil ? Color.white : Theme.water,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .frame(width: 260, height: 260)
                .animation(.easeOut(duration: 0.2), value: foundCode)
                .accessibilityHidden(true)
            VStack {
                Text("Point at the code on your Mac.")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.top, 64)
                Spacer()
                PasteLinkButton(kind: .glass, onLink: found)
                    .padding(.bottom, 16)
            }
        }
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.impact(weight: .light), trigger: foundCode) { old, new in old == nil && new != nil }
    }

    /// The aim frame turns the water colour, then pairing starts.
    private func codeRead(_ code: String) {
        guard foundCode == nil else { return }
        foundCode = code
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            found(code)
        }
    }
}

/// Four rounded corners of the aim frame.
struct AimFrame: Shape {
    func path(in rect: CGRect) -> Path {
        let arm = rect.width * 0.2, radius = rect.width * 0.1
        let inset = rect.insetBy(dx: 3, dy: 3)
        var path = Path()
        let (minX, minY, maxX, maxY) = (inset.minX, inset.minY, inset.maxX, inset.maxY)
        path.move(to: CGPoint(x: minX, y: minY + arm))
        path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX + arm, y: minY), radius: radius)
        path.addLine(to: CGPoint(x: minX + arm, y: minY))
        path.move(to: CGPoint(x: maxX - arm, y: minY))
        path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + arm), radius: radius)
        path.addLine(to: CGPoint(x: maxX, y: minY + arm))
        path.move(to: CGPoint(x: maxX, y: maxY - arm))
        path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - arm, y: maxY), radius: radius)
        path.addLine(to: CGPoint(x: maxX - arm, y: maxY))
        path.move(to: CGPoint(x: minX + arm, y: maxY))
        path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX, y: maxY - arm), radius: radius)
        path.addLine(to: CGPoint(x: minX, y: maxY - arm))
        return path
    }
}

/// S02 Camera unavailable. Paste leads, because it always works.
struct NoCameraView: View {
    let paste: (String) -> Void
    let openSettings: () -> Void

    var body: some View {
        PairingLayout {
            PairingMessage(symbol: "video.slash",
                           title: Text("Camera isn’t available"),
                           detail: Text("Allow camera access in Settings, or copy the pairing link on your Mac and paste it here."))
        } buttons: {
            PasteLinkButton(kind: .primary, onLink: paste)
            SecondaryButton(title: "Open Settings", action: openSettings)
        }
    }
}

// MARK: - S03 Connecting, Check the code, Paired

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
                            .padding(.top, 10)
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
        PairingStack(spacing: 16) {
            HStack(spacing: 10) {
                device("desktopcomputer")
                ProgressView()
                device(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
            }
            .accessibilityHidden(true)
            Text("Connecting to \(macName)…")
                .font(.title2.bold())
                .foregroundStyle(Theme.label)
                .padding(.top, 14)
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
            HStack(spacing: 16) {
                group(first)
                if !second.isEmpty { group(second) }
            }
            VStack(spacing: 8) {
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
        HStack(spacing: 6) {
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
            PairingStack(spacing: 16) {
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
                    .padding(.top, 8)
            }
        } buttons: {
            EmptyView()
        }
        .sensoryFeedback(.success, trigger: shown)
        .onAppear { shown = true }
    }
}

// MARK: - S04 Problems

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

// MARK: - S05 Local Network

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

// MARK: - Previews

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

#Preview("Problem") {
    ProblemView(problem: .wrongMac, scanAgain: {}, done: {})
}

#Preview("No camera") {
    NoCameraView(paste: { _ in }, openSettings: {})
}

#Preview("Local Network") {
    LocalNetworkScreen(cancel: {})
}
