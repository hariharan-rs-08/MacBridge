import BridgeCore
import CompanionHost
import SwiftUI

struct RootView: View {
    let controller: CompanionController
    /// `-demo` screenshots ignore `macbridge://` so the sample screen stays put.
    var acceptsExternalLinks = true
    @State private var scanning = false
    @State private var showingSettings = false
    @State private var showingAutomations = false
    @State private var showingAlerts = false

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    if controller.mac != nil {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu("More", systemImage: "ellipsis.circle") {
                                Button("Automations", systemImage: "gearshape.2") { showingAutomations = true }
                                Button("Alerts", systemImage: "bell") { showingAlerts = true }
                                Button("Settings", systemImage: "gearshape") { showingSettings = true }
                            }
                        }
                    }
                }
        }
        .overlay(alignment: .top) {
            if controller.localNetworkDenied { LocalNetworkBanner() }
        }
        .sheet(isPresented: $scanning) {
            ScanSheet { text in
                Log.ui.info("Pairing code received from the scanner or paste (\(text.count, privacy: .public) characters)")
                scanning = false
                controller.handleScanned(text)
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(controller: controller)
        }
        .sheet(isPresented: $showingAutomations) { AutomationsScreen(model: controller.automations) }
        .sheet(isPresented: $showingAlerts) { AlertsScreen(model: controller.automations) }
        .onAppear { controller.automations.onNewAlert = { LocalAlerts.show($0) } }
        .onOpenURL { url in
            guard acceptsExternalLinks else {
                Log.app.info("Ignored an opened URL (demo mode)")
                return
            }
            Log.app.info("Opened URL with scheme \(url.scheme ?? "none", privacy: .public)")
            controller.open(url)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch controller.screen {
        case .welcome:
            WelcomeView(nearby: controller.nearby.map(\.name), macOnCable: controller.macOnCable?.name,
                        scan: { scanning = true }, paste: { controller.handleScanned($0) },
                        pairOverUSB: { controller.pairOverUSB() })
        case let .pairing(phase):
            PairingProgressView(phase: phase) { controller.cancelPairing() }
        case let .pairingProblem(problem):
            ProblemView(problem: problem) {
                controller.dismissProblem()
                scanning = true
            } done: {
                controller.dismissProblem()
            }
        case let .mac(screen):
            MacView(controller: controller, screen: screen) { scanning = true }
        }
    }
}

/// I1.
struct WelcomeView: View {
    let nearby: [String]
    /// A Mac on the USB cable that offers pairing (docs 7.4).
    var macOnCable: String?
    let scan: () -> Void
    let paste: (String) -> Void
    var pairOverUSB: () -> Void = {}

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "laptopcomputer.and.iphone")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Connect to your Mac").font(.title.bold())
            Text("On your Mac, open the MacBridge menu and choose Pair a Device. Then scan the code.")
                .multilineTextAlignment(.center)
            Text("MacBridge will ask to find devices on your local network.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if !nearby.isEmpty {
                Label("Seen nearby: \(nearby.joined(separator: ", "))", systemImage: "wifi")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if let macOnCable {
                VStack(spacing: 8) {
                    Label("\(macOnCable) is connected by cable", systemImage: "cable.connector")
                        .font(.callout.weight(.semibold))
                    Text("Pair without a code. You'll confirm on the Mac.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button {
                        Log.ui.info("Pair over USB tapped")
                        pairOverUSB()
                    } label: {
                        Text("Pair over USB").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("pairOverUSB")
                }
                .padding(16)
                .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                Button(action: scan) {
                    Text("Scan Code").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            } else {
                Button(action: scan) {
                    Text("Scan Code").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            PairingLinkPasteButton(onLink: paste)
        }
        .padding(24)
        .frame(maxWidth: 520)
    }
}

/// A pairing link from the clipboard, whether it arrived as a URL or as text.
struct PairingLinkPaste: Transferable {
    var text: String

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (url: URL) in PairingLinkPaste(text: url.absoluteString) }
        ProxyRepresentation { (text: String) in PairingLinkPaste(text: text) }
    }
}

struct PairingLinkPasteButton: View {
    let onLink: (String) -> Void

    var body: some View {
        PasteButton(payloadType: PairingLinkPaste.self) { items in
            if let text = items.first?.text {
                Log.ui.info("Pairing link pasted")
                onLink(text)
            } else {
                Log.ui.error("Paste: the clipboard held no usable pairing link")
            }
        }
        .accessibilityLabel("Paste pairing link")
    }
}

/// Scanner with the paste fallback (decision log: devices without a camera).
struct ScanSheet: View {
    let found: (String) -> Void
    @State private var cameraProblem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if let cameraProblem {
                    ContentUnavailableView("Camera unavailable", systemImage: "camera.fill", description: Text(cameraProblem))
                } else {
                    QRScannerView(onCode: found) { cameraProblem = $0 }
                        .ignoresSafeArea()
                }
                VStack(spacing: 12) {
                    Text("Point at the code on your Mac.")
                        .padding(8)
                        .background(.regularMaterial, in: Capsule())
                    PairingLinkPasteButton(onLink: found)
                }
                .padding(.bottom, 32)
            }
            .navigationTitle("Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

/// I3.
struct PairingProgressView: View {
    let phase: CompanionController.PairingPhase
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            switch phase {
            case let .connecting(name):
                ProgressView()
                Text("Connecting to “\(name)”…")
            case let .awaitingApproval(_, code, deadline):
                Text("Check the code").font(.title2.bold())
                Text("Does your Mac show the same code?")
                Text(spaced(code))
                    .font(.system(size: 48, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .accessibilityLabel(code.map(String.init).joined(separator: " "))
                Text("Approve it on your Mac.")
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let seconds = max(0, Int(deadline.timeIntervalSince(context.date)))
                    Text("Waiting… (\(seconds / 60):\(String(format: "%02d", seconds % 60)))")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Cancel", role: .cancel, action: cancel)
        }
        .padding(24)
    }

    private func spaced(_ code: String) -> String {
        code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
    }
}

/// I4.
struct ProblemView: View {
    let problem: CompanionController.PairingProblem
    let scanAgain: () -> Void
    let done: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Couldn't pair", systemImage: "exclamationmark.triangle")
        } description: {
            Text(problem.message)
        } actions: {
            if problem != .addressNotAllowed {
                Button("Scan Again", action: scanAgain).buttonStyle(.borderedProminent)
            }
            Button("OK", action: done)
        }
    }
}

/// I2 (shown over any screen, checked again on returning to the app).
struct LocalNetworkBanner: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("MacBridge can't reach your Mac").font(.headline)
            Text("Local Network access is off for MacBridge. Settings › Privacy & Security › Local Network › MacBridge")
                .font(.callout)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.yellow.opacity(0.25), in: RoundedRectangle(cornerRadius: 12))
        .padding()
    }
}
