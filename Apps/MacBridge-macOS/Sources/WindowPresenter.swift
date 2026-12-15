import AgentAutomation
import AgentHost
import AgentServer
import AppKit
import SwiftUI

/// Opens the app's windows from AppKit (menu-bar apps have no main window).
@MainActor
final class WindowPresenter {
    private let controller: AgentController
    private let controls: ControlSettingsStore
    private let developer: DeveloperSettingsStore
    private var windows: [String: NSWindow] = [:]
    var automations: (AutomationEngine, WebhookStore)?

    init(controller: AgentController, controls: ControlSettingsStore, developer: DeveloperSettingsStore) {
        self.controller = controller
        self.controls = controls
        self.developer = developer
    }

    func showGrantRequest(_ request: GrantRequestEvent) {
        let key = "grant-\(request.id)"
        show(key, title: "Permission Request") {
            GrantRequestView(request: request, controller: self.controller) { [weak self] in self?.close(key) }
        }
    }

    func showAutomations() {
        guard let (engine, webhooks) = automations else { return }
        show("automations", title: "Automations") {
            AutomationsView(engine: engine, webhooks: webhooks, controls: self.controls)
        }
    }

    func showAuditLog() {
        show("audit", title: "Audit Log") { AuditLogView(controller: self.controller) }
    }

    func showWelcome() {
        show("welcome", title: "Welcome to MacBridge") {
            WelcomeView(controller: self.controller) { [weak self] pairNow in
                Onboarding.isDone = true
                Log.ui.notice("Onboarding done (pair now: \(pairNow, privacy: .public))")
                self?.close("welcome")
                Task {
                    await self?.controller.start()
                    if pairNow { self?.showPairing() }
                }
            }
        }
    }

    func showPairing() {
        show("pairing", title: "Pair a Device") {
            PairingView(controller: self.controller) { [weak self] in self?.close("pairing") }
        }
    }

    func showApproval(_ approval: PendingApproval) {
        show("approval-\(approval.id)", title: "Allow a Device") {
            ApprovalView(approval: approval, controller: self.controller) { [weak self] in
                self?.close("approval-\(approval.id)")
            }
        }
    }

    func showSettings() {
        show("settings", title: "MacBridge Settings") {
            SettingsView(controller: self.controller, controls: self.controls, developer: self.developer)
        }
    }

    func showDevices() {
        show("devices", title: "Devices") { DevicesView(controller: self.controller) }
    }

    private func show<Content: View>(_ key: String, title: String, @ViewBuilder content: () -> Content) {
        NSApp.activate()
        if let window = windows[key] {
            Log.ui.debug("Window \(key, privacy: .public) brought forward")
            window.makeKeyAndOrderFront(nil)
            return
        }
        Log.ui.info("Window \(key, privacy: .public) opened")
        // Pin each screen to its ideal height. Screens set a fixed width and
        // wrap text, so without this the window's min/max content size (which
        // NSHostingController keeps in sync) flips between two heights for the
        // same text, the window re-runs constraints until AppKit gives up,
        // and the menu-bar app terminates on that exception (seen on the
        // Welcome window at first launch).
        let window = NSWindow(contentViewController: NSHostingController(
            rootView: content().fixedSize(horizontal: false, vertical: true)))
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        windows[key] = window
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.windowClosed(key)
            }
        }
    }

    private func windowClosed(_ key: String) {
        windows[key] = nil
        Log.ui.debug("Window \(key, privacy: .public) closed")
        if key == "pairing" {
            Log.ui.info("Pairing window closed; pairing cancelled")
            controller.cancelPairing()
        }
    }

    func close(_ key: String) {
        windows[key]?.close()
    }
}
