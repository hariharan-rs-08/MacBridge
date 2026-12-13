import BridgeCore
import CompanionHost
import CompanionRenderer
import LocalAuthentication
import SwiftUI

/// I5–I8 for the paired Mac.
struct MacView: View {
    let controller: CompanionController
    let screen: CompanionController.MacScreen
    let scan: () -> Void

    private var name: String { controller.mac?.agentName ?? "Your Mac" }

    var body: some View {
        switch screen {
        case .identityChanged:
            identityChanged
        case .removed:
            ContentUnavailableView {
                Label("\(name) removed this device", systemImage: "iphone.slash")
            } description: {
                Text("To connect again, pair from the Mac.")
            } actions: {
                Button("Pair Again") { Task { await controller.pairAgain(); scan() } }
                    .buttonStyle(.borderedProminent)
                Button("OK") { Task { await controller.pairAgain() } }
            }
        default:
            dashboard
        }
    }

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StatusChip(screen: screen)
                if let notice = notice {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(notice.title).font(.headline)
                        if let detail = notice.detail { Text(detail).foregroundStyle(.secondary) }
                        if screen == .unreachable {
                            Button("Try Again") { Task { await controller.retry() } }
                                .buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                }
                if let error = controller.widgets.lastActionError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
                Dashboard(widgets: controller.widgets, connected: isConnected)
            }
            .padding()
        }
        .navigationTitle(name)
        .sheet(item: Binding(get: { controller.widgets.confirmationRequest },
                             set: { if $0 == nil { controller.widgets.cancelConfirmation() } })) { request in
            ConfirmActionSheet(request: request, macName: name, widgets: controller.widgets)
                .presentationDetents([.medium])
        }
    }

    private var isConnected: Bool { if case .connected = screen { true } else { false } }

    /// I6 wording.
    private var notice: (title: String, detail: String?)? {
        switch screen {
        case .unavailable(.sleeping):
            ("\(name) is asleep", "MacBridge can't wake it; it reconnects when the Mac wakes.")
        case .unavailable(.userSwitched):
            ("\(name) is being used by another account", nil)
        case .unavailable(.paused):
            ("Sharing is paused on \(name)", nil)
        case .unreachable:
            ("Can't reach \(name)", "Is it on and on the same network? If it moved to a new network, choose Share on This Network in its menu bar.")
        case let .updateNeeded(advice):
            switch advice {
            case .updateCompanion:
                ("Update this app", "\(name) uses a newer MacBridge (\(controller.macVersion ?? "?")) than this app (\(AppEnvironment.version)).")
            case .updateMac:
                ("Update MacBridge on your Mac", "This app (\(AppEnvironment.version)) is newer than MacBridge on \(name) (\(controller.macVersion ?? "?")).")
            case .unknown:
                ("Update needed", "MacBridge on this device and on \(name) can't talk to each other. Update the older one.")
            }
        default:
            nil
        }
    }

    /// I7.
    private var identityChanged: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "exclamationmark.shield.fill").font(.system(size: 56)).foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("\(name)'s identity has changed").font(.title2.bold()).multilineTextAlignment(.center)
            Text("This happens after MacBridge is reinstalled or moved to a new Mac. It can also mean another computer is pretending to be your Mac.")
                .multilineTextAlignment(.center)
            Text("To keep using it, pair again from the Mac.").multilineTextAlignment(.center)
            Spacer()
            Button { Task { await controller.pairAgain(); scan() } } label: {
                Text("Pair Again").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            Button("Remove This Mac", role: .destructive) { Task { await controller.forgetMac() } }
        }
        .padding(24)
        .frame(maxWidth: 520)
    }
}

/// I5 status chip.
struct StatusChip: View {
    let screen: CompanionController.MacScreen

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(color.opacity(0.12), in: Capsule())
            .accessibilityElement(children: .combine)
    }

    private var text: String {
        switch screen {
        case let .connected(kind): "Connected · \(kind == .usb ? "USB" : "Wi-Fi")"
        case .connecting: "Connecting…"
        case .reconnecting: "Reconnecting…"
        case .backgrounded: "Paused in the background"
        case .unavailable(.sleeping): "Asleep"
        case .unavailable(.paused): "Sharing paused"
        case .unavailable(.userSwitched): "Another user"
        case .unreachable: "Can't reach"
        case .updateNeeded: "Update needed"
        case .identityChanged, .removed: "Not connected"
        }
    }

    private var symbol: String {
        switch screen {
        case .connected: "circle.fill"
        case .connecting, .reconnecting, .backgrounded: "circle.dotted"
        default: "exclamationmark.circle"
        }
    }

    private var color: Color {
        switch screen {
        case .connected: .green
        case .connecting, .reconnecting, .backgrounded: .secondary
        default: .orange
        }
    }
}

/// The Mac's widgets (ADR-020), drawn by the renderer; dimmed with
/// "Updated N s ago" when the values are old (I5, docs 4.11).
struct Dashboard: View {
    let widgets: LiveWidgets
    let connected: Bool
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if widgets.widgets.isEmpty {
            ContentUnavailableView(
                connected ? (widgets.problem ?? "No widgets yet") : "Waiting for the Mac",
                systemImage: "square.grid.2x2",
                description: Text(connected ? "Widgets from your Mac appear here." : "Widgets appear once the Mac is connected."))
            .opacity(connected ? 1 : 0.6)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let stale = !connected || widgets.isStale(now: context.date)
                VStack(alignment: .leading, spacing: 12) {
                    if stale, let age = widgets.secondsSinceUpdate(now: context.date), age > 6 {
                        Text("Updated \(Int(age)) s ago").font(.footnote).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(widgets.widgets) { widget in
                            WidgetCard(widget: widget, source: widgets)
                        }
                    }
                    .opacity(stale ? 0.55 : 1)
                }
            }
        }
    }

    private var columns: [GridItem] {
        let count = sizeClass == .regular ? 2 : 1
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }
}

struct SettingsView: View {
    let controller: CompanionController
    @Environment(\.dismiss) private var dismiss
    @State private var confirmForget = false
    @State private var diagnostics: URL?

    var body: some View {
        NavigationStack {
            Form {
                if let mac = controller.mac {
                    Section("Mac") {
                        LabeledContent("Name", value: mac.agentName)
                        if let version = controller.welcome?.agentVersion { LabeledContent("MacBridge on the Mac", value: version) }
                        Button("Forget This Mac", role: .destructive) { confirmForget = true }
                    }
                }
                Section("This device") {
                    LabeledContent("App version", value: AppEnvironment.version)
                    LabeledContent("Key storage", value: controller.keyStorage == .secureEnclave ? "Secure Enclave" : "Software")
                }
                Section {
                    if let diagnostics {
                        ShareLink("Share Diagnostics", item: diagnostics)
                    } else {
                        Button("Prepare Diagnostics") { Task { diagnostics = await prepareDiagnostics() } }
                    }
                } footer: {
                    Text("For bug reports. Contains no keys, codes or full network addresses.")
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Forget \(controller.mac?.agentName ?? "this Mac")?", isPresented: $confirmForget) {
                Button("Forget", role: .destructive) {
                    Task { await controller.forgetMac() }
                    dismiss()
                }
            } message: {
                Text("This device is removed from the Mac too. You can pair again later.")
            }
        }
    }

    private func prepareDiagnostics() async -> URL? {
        let report = await CompanionDiagnostics.report(controller, systemVersion: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
                                                       model: AppEnvironment.modelIdentifier())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MacBridge-iPhone-diagnostics.txt")
        do {
            try report.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

/// UX I9: a high-impact action needs the device owner (docs 6.7).
struct ConfirmActionSheet: View {
    let request: LiveWidgets.ConfirmationRequest
    let macName: String
    let widgets: LiveWidgets
    @State private var failed = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text(request.title).font(.title3.bold()).multilineTextAlignment(.center)
            Text("This happens on \(macName). Unsaved work in the app may be lost.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            if failed { Text("Not confirmed.").foregroundStyle(.red) }
            Button {
                Task { await confirm() }
            } label: {
                Text("Confirm").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
            Button("Cancel", role: .cancel) { widgets.cancelConfirmation() }
        }
        .padding(24)
    }

    /// Face ID, Touch ID or the passcode (LocalAuthentication).
    private func confirm() async {
        let context = LAContext()
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: request.title) {
                widgets.confirm()
            }
        } catch {
            // No passcode set at all: the sheet itself is the confirmation.
            if (error as? LAError)?.code == .passcodeNotSet { widgets.confirm() } else { failed = true }
        }
    }
}
