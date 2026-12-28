import BridgeDesign
import CompanionHost
import CompanionRenderer
import SwiftUI

struct RootView: View {
    let controller: CompanionController
    /// `-demo` screenshots ignore `macbridge://` so the sample screen stays put.
    var acceptsExternalLinks = true
    /// Which alerts were read here: the badge and the Alerts screen share it.
    @State private var alertReadState = AlertReadState()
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
            .environment(alertReadState)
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

extension CompanionController.PairingPhase {
    var macName: String {
        switch self {
        case let .connecting(name), let .awaitingApproval(name, _, _): name
        }
    }
}
