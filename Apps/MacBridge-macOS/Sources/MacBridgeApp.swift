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
            Image(systemName: delegate.controller.menuSymbol)
                .accessibilityLabel("MacBridge")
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
    var automations: AutomationEngine?
    var usb: USBBridge?
    lazy var windows = WindowPresenter(controller: controller, controls: controlSettings, developer: developerSettings)
    private var watcher: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Updates.shared.start()
        let engine = FeatureHandlers.register(with: controller, controls: controlSettings, developer: developerSettings, webhooks: webhooks)
        automations = engine
        windows.automations = (engine, webhooks)
        startUSB()
        if let index = CommandLine.arguments.firstIndex(of: "--self-check"), index + 1 < CommandLine.arguments.count {
            Task { await SelfCheck.run(writingTo: CommandLine.arguments[index + 1]) }
            return
        }
        if Onboarding.isDone {
            Task { await controller.start() }
        } else {
            windows.showWelcome()
        }
        watcher = Task { [weak self] in await self?.watchForApprovals() }
    }

    /// USB pipes through usbmuxd (ADR-016); only while this account is at the screen (4.17).
    private func startUSB() {
        let controller = controller
        let bridge = USBBridge(keys: { id in await controller.usbLinkKey(for: id) },
                               bridgePort: { await MainActor.run { controller.usbBridgePort } })
        usb = bridge
        Task { await bridge.start() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { _ in
            Task { await bridge.stop() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { await bridge.start() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        let controller = controller
        let done = DispatchSemaphore(value: 0)
        Task { await controller.shutDown(); done.signal() }
        _ = done.wait(timeout: .now() + 1)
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
    var menuSymbol: String {
        switch sharing {
        case .on: "laptopcomputer.and.iphone"
        case .paused, .off, .starting, .asleep, .otherUser, .untrustedNetwork, .offline: "laptopcomputer"
        case .failed: "exclamationmark.triangle"
        }
    }
}
