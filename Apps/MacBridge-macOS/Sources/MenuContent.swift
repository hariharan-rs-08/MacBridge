import AgentHost
import AppKit
import SwiftUI

/// UX M2: the menu-bar menu.
struct MenuContent: View {
    let controller: AgentController
    let windows: WindowPresenter

    var body: some View {
        Text(statusLine)
        if controller.sharing == .untrustedNetwork {
            Text("MacBridge isn't visible here.")
            Button("Share on This Network") { Task { await controller.trustCurrentNetwork() } }
        }
        if case .on = controller.sharing {
            let connected = controller.devices.filter(\.connected).count
            Text(connected == 1 ? "1 device connected" : "\(connected) devices connected")
        }
        Divider()
        Button("Pair a Device…") { windows.showPairing() }
            .disabled(!isOn)
        Button("Devices…") { windows.showDevices() }
        switch controller.sharing {
        case .on:
            Button("Pause Sharing") { Task { await controller.pause() } }
        case .paused, .failed, .off:
            Button("Resume Sharing") { Task { await controller.start() } }
        case .starting, .asleep, .otherUser, .untrustedNetwork, .offline:
            EmptyView()
        }
        Divider()
        Button("Settings…") { windows.showSettings() }
            .keyboardShortcut(",")
        Button("About MacBridge") {
            NSApp.activate()
            NSApp.orderFrontStandardAboutPanel(nil)
        }
        Button("Quit MacBridge") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var isOn: Bool { if case .on = controller.sharing { true } else { false } }

    private var statusLine: String {
        switch controller.sharing {
        case .on: "● Sharing on \(controller.currentTrustedNetwork.map { "“\($0.label)”" } ?? "every network")"
        case .starting: "Starting…"
        case .paused: "○ Sharing paused"
        case .off: "○ Sharing off"
        case .asleep: "○ Paused while the Mac sleeps"
        case .otherUser: "○ Paused while another user is using this Mac"
        case .untrustedNetwork: "○ Sharing paused on this network"
        case .offline: "○ Not connected to a network"
        case let .failed(reason): "⚠︎ \(reason)"
        }
    }
}
