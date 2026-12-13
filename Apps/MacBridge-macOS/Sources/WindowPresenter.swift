import AgentHost
import AgentServer
import AppKit
import SwiftUI

/// Opens the app's windows from AppKit (menu-bar apps have no main window).
@MainActor
final class WindowPresenter {
    private let controller: AgentController
    private var windows: [String: NSWindow] = [:]

    init(controller: AgentController) {
        self.controller = controller
    }

    func showWelcome() {
        show("welcome", title: "Welcome to MacBridge") {
            WelcomeView(controller: self.controller) { [weak self] pairNow in
                Onboarding.isDone = true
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
        show("settings", title: "MacBridge Settings") { SettingsView(controller: self.controller) }
    }

    func showDevices() {
        show("devices", title: "Devices") { DevicesView(controller: self.controller) }
    }

    private func show<Content: View>(_ key: String, title: String, @ViewBuilder content: () -> Content) {
        NSApp.activate()
        if let window = windows[key] {
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: content()))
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
        if key == "pairing" { controller.cancelPairing() }
    }

    func close(_ key: String) {
        windows[key]?.close()
    }
}
