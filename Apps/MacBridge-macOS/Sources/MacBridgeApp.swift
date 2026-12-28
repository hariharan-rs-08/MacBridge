import AgentAutomation
import AgentHost
import AgentUSB
import AppKit
import SwiftUI

/// Menu-bar app hosting the agent (ADR-015). This target is the composition
/// root (docs 3.4): it creates the controller, registers feature handlers,
/// and shows the screens of UX M1–M5.
@main
struct MacBridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(controller: delegate.controller, windows: delegate.windows)
        } label: {
            delegate.controller.menuBarIcon
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    let controller = AgentController(dependencies: .production(agentVersion: AppDelegate.version))
    let controlSettings = ControlSettingsStore()
    let developerSettings = DeveloperSettingsStore()
    let webhooks = WebhookStore()
    let webhookRunner = WebhookRunner()
    var automations: AutomationEngine?
    var usb: USBBridge?
    lazy var windows = WindowPresenter(controller: controller, controls: controlSettings, developer: developerSettings)
    private var watcher: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.notice("MacBridge \(AppDelegate.version, privacy: .public) launched")
        let engine = FeatureHandlers.register(with: controller, controls: controlSettings, developer: developerSettings, webhooks: webhooks,
                                              webhookRunner: webhookRunner)
        automations = engine
        windows.automations = (engine, webhooks)
        startUSB()
        if let index = CommandLine.arguments.firstIndex(of: "--self-check"), index + 1 < CommandLine.arguments.count {
            Log.app.notice("Running the self-check")
            Task { await SelfCheck.run(writingTo: CommandLine.arguments[index + 1]) }
            return
        }
        if Onboarding.isDone {
            Log.app.info("Onboarding already done; starting the agent")
            Task { await controller.start() }
        } else {
            Log.app.notice("First launch: showing the welcome window")
            windows.showWelcome()
        }
        watcher = Task { [weak self] in await self?.watchForApprovals() }
    }

    /// USB pipes through usbmuxd (ADR-016); only while this account is at the screen (4.17).
    private func startUSB() {
        let controller = controller
        let bridge = USBBridge(keys: { id in await controller.usbLinkKey(for: id) },
                               bridgePort: { await MainActor.run { controller.usbBridgePort } },
                               pairing: USBBridge.Pairing(
                                   identify: { await MainActor.run { controller.usbPairingIdentity() } },
                                   offer: { await controller.usbPairingOffer() }))
        usb = bridge
        Task { await bridge.start() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in
            Log.app.info("User session became inactive; stopping USB")
            Task { await bridge.stop() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
            Log.app.info("User session became active; starting USB")
            Task { await bridge.start() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.app.notice("MacBridge terminating; shutting the agent down")
        let controller = controller
        let done = DispatchSemaphore(value: 0)
        Task { await controller.shutDown(); done.signal() }
        if done.wait(timeout: .now() + 1) == .timedOut {
            Log.app.error("Agent shutdown didn't finish within 1 s; quitting anyway")
        }
    }

    /// A pairing request brings the approval window forward (UX M4), and a
    /// store or identity problem shows its notice.
    private func watchForApprovals() async {
        while !Task.isCancelled {
            let pending = controller.pendingApprovals
            if let first = pending.first { windows.showApproval(first) }
            if let request = controller.pendingGrantRequests.first { windows.showGrantRequest(request) }
            if controller.storeProblem != nil || controller.identityRenewed { windows.showDevices() }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                withObservationTracking {
                    _ = controller.pendingApprovals
                    _ = controller.pendingGrantRequests
                    _ = controller.storeProblem
                    _ = controller.identityRenewed
                } onChange: {
                    continuation.resume()
                }
            }
        }
    }
}

enum Onboarding {
    static var isDone: Bool {
        get { UserDefaults.standard.bool(forKey: "onboardingDone") }
        set { UserDefaults.standard.set(newValue, forKey: "onboardingDone") }
    }
}

extension AgentController {
    /// The Two Spans template glyph (Kit: Menu-bar icon). macOS colours it.
    /// Sharing shows the solid bridge, paused swaps the piers for a pause
    /// symbol, a failure keeps the warning triangle, and every other state
    /// shows the bridge dimmed.
    @ViewBuilder
    var menuBarIcon: some View {
        switch sharing {
        case .on:
            Image("MenuBarSharing")
                .accessibilityLabel("MacBridge, sharing")
        case .paused:
            Image("MenuBarPaused")
                .accessibilityLabel("MacBridge, sharing paused")
        case .failed:
            Image(systemName: "exclamationmark.triangle")
                .accessibilityLabel("MacBridge")
        case .off, .starting, .asleep, .otherUser, .untrustedNetwork, .offline:
            Image(nsImage: MenuBarGlyph.dimmedSharing)
                .accessibilityLabel("MacBridge")
        }
    }
}

/// The status item draws its label as an image and ignores SwiftUI opacity,
/// so the dimmed glyph is a template image with the reduced alpha drawn in.
@MainActor
enum MenuBarGlyph {
    static let dimmedSharing: NSImage = {
        guard let source = NSImage(named: "MenuBarSharing") else { return NSImage() }
        let image = NSImage(size: source.size, flipped: false) { rect in
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.45)
            return true
        }
        image.isTemplate = true
        return image
    }()
}
