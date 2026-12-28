import AgentCapabilities
import AgentHost
import AppKit
import BridgeDesign
import SwiftUI
import UniformTypeIdentifiers

/// UX M7: trusted networks (ADR-019).
struct SettingsView: View {
    let controller: AgentController
    let controls: ControlSettingsStore
    let developer: DeveloperSettingsStore
    @State private var editing: String?
    @State private var newLabel = ""
    @State private var availableShortcuts: [String] = []

    var body: some View {
        TabView {
            networks.tabItem { Label("Networks", systemImage: "wifi") }
            ControlsSettingsView(controller: controller, controls: controls)
                .tabItem { Label("Controls", systemImage: "slider.horizontal.3") }
            DeveloperSettingsView(developer: developer)
                .tabItem { Label("Developer", systemImage: "hammer") }
            ClaudeSettingsView(usage: FeatureHandlers.claudeUsage)
                .tabItem { Label("Claude", systemImage: "sparkle") }
            AntigravitySettingsView(usage: FeatureHandlers.antigravityUsage)
                .tabItem { Label("Antigravity", systemImage: "atom") }
        }
        .frame(width: 560, height: 460)
    }

    private var networks: some View {
        Form {
            Section {
                if let networks = controller.trust?.networks, !networks.isEmpty {
                    ForEach(networks) { network in
                        HStack {
                            VStack(alignment: .leading) {
                                if editing == network.fingerprint {
                                    TextField("Name", text: $newLabel)
                                        .onSubmit {
                                            Log.ui.info("Trusted network renamed to \(newLabel)")
                                            controller.renameTrustedNetwork(network.fingerprint, to: newLabel)
                                            editing = nil
                                        }
                                } else {
                                    Text(network.label)
                                }
                                Text(detail(network)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if controller.currentTrustedNetwork?.fingerprint == network.fingerprint {
                                Text("Current").font(.caption).foregroundStyle(Theme.normal)
                            }
                            Button("Rename") {
                                newLabel = network.label
                                editing = network.fingerprint
                            }
                            Button("Remove", role: .destructive) {
                                Log.ui.notice("Trusted network \(network.label) removed")
                                Task { await controller.removeTrustedNetwork(network.fingerprint) }
                            }
                        }
                    }
                } else {
                    Text("No trusted networks yet. Pairing a device, or Share on This Network in the menu, adds the current one.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Trusted networks")
            } footer: {
                Text("MacBridge listens only on these networks. It recognises them by their router, without reading the Wi-Fi name.")
            }
            Section {
                Toggle("Share on every network", isOn: Binding(
                    get: { controller.trust?.shareOnEveryNetwork ?? false },
                    set: { on in
                        Log.ui.notice("Share on every network \(on ? "on" : "off", privacy: .public)")
                        Task { await controller.setShareOnEveryNetwork(on) }
                    }))
            } footer: {
                Text("Not recommended: on public networks other people could try to connect. Paired devices still need their keys.")
            }
        }
        .formStyle(.grouped)
    }

    private func detail(_ network: TrustedNetwork) -> String {
        let kind = network.interfaceType == "wifi" ? "Wi-Fi" : network.interfaceType == "ethernet" ? "Ethernet" : "Network"
        let certainty = network.certain ? "" : " · less certain (router not readable)"
        return "\(kind) · added \(network.addedAt.formatted(date: .abbreviated, time: .omitted))\(certainty)"
    }
}

/// What devices may do (docs 6.7, requirements 2.4).
struct ControlsSettingsView: View {
    let controller: AgentController
    let controls: ControlSettingsStore
    @State private var shortcuts: [String] = []

    var body: some View {
        Form {
            Section("Apps devices may open") {
                ForEach(controls.settings.launchableApps, id: \.self) { bundleID in
                    HStack {
                        Text(appName(bundleID))
                        Spacer()
                        Button("Remove") { controls.setLaunchableApps(controls.settings.launchableApps.filter { $0 != bundleID }) }
                    }
                }
                Button("Add App…") { addApp() }
            }
            Section {
                if shortcuts.isEmpty {
                    Text("No Shortcuts found on this Mac.").foregroundStyle(.secondary)
                }
                ForEach(shortcuts, id: \.self) { name in
                    Toggle(name, isOn: Binding(get: { controls.settings.shortcuts.contains(name) },
                                               set: { controls.setShortcut(name, allowed: $0) }))
                }
            } header: {
                Text("Shortcuts devices may run")
            } footer: {
                Text("A Shortcut can do anything you can do. Only allow ones you'd run yourself.")
            }
            Section {
                ForEach(PermissionGroups.all, id: \.0) { permission, title in
                    Toggle(title, isOn: Binding(get: { controller.allowedWhileLocked(permission) },
                                                set: { on in
                                                    Log.ui.info("\(permission.rawValue, privacy: .public) allowed while locked: \(on, privacy: .public)")
                                                    Task { await controller.setAllowedWhileLocked(permission, on) }
                                                }))
                }
            } header: {
                Text("Allowed while this Mac is locked")
            }
        }
        .formStyle(.grouped)
        .task { shortcuts = await MacSystemControls().shortcutNames() }
    }

    private func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let ids = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
        controls.setLaunchableApps(Array(Set(controls.settings.launchableApps + ids)).sorted())
    }
}

/// The developer dashboard (FR-08), off by default.
struct DeveloperSettingsView: View {
    let developer: DeveloperSettingsStore

    var body: some View {
        Form {
            Section {
                Toggle("Show developer status on devices", isOn: Binding(get: { developer.settings.enabled },
                                                                          set: { on in developer.update { $0.enabled = on } }))
            } footer: {
                Text("Test results, simulators, repositories and running builds. Devices also need the permission in Devices.")
            }
            Section("Folders with test results") {
                ForEach(developer.settings.resultFolders, id: \.self) { path in
                    HStack {
                        Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove") { developer.update { $0.resultFolders.removeAll { $0 == path } } }
                    }
                }
                Button("Add Folder…") { if let url = chooseFolder() { developer.update { $0.resultFolders.append(url.path) } } }
            }
            Section {
                ForEach(developer.settings.repositories, id: \.self) { path in
                    HStack {
                        Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove") { developer.update { $0.repositories.removeAll { $0 == path } } }
                    }
                }
                Button("Add Repository…") { if let url = chooseFolder() { developer.update { $0.repositories.append(url.path) } } }
            } header: {
                Text("Git repositories")
            } footer: {
                Text("Read only. A repository whose own settings could run programs isn't read.")
            }
        }
        .formStyle(.grouped)
        .disabled(false)
    }

    /// An open dialog, so macOS grants access to protected folders (docs 6.13).
    private func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Claude widget: connects Claude Code's status line (ClaudeCodeLink).
struct ClaudeSettingsView: View {
    let usage: ClaudeUsageState
    private let link = ClaudeCodeLink()
    @State private var status: ClaudeCodeLink.Status = .notConnected
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Claude Code") {
                    switch status {
                    case .connected: Text("Connected")
                    case .notConnected: Text("Not connected")
                    case .unreadableSettings: Text("Settings file unreadable").foregroundStyle(Theme.critical)
                    }
                }
                if status == .connected {
                    Button("Disconnect") { change { try link.disconnect() } }
                } else {
                    Button("Connect Claude Code") { change { try link.connect() } }
                        .disabled(status == .unreadableSettings)
                }
                if let problem {
                    Text(problem).foregroundStyle(Theme.critical)
                }
            } footer: {
                Text("""
                Shows your Pro or Max plan’s 5-hour and weekly usage limits, and today’s Claude Code sessions, in the \
                Claude widget. MacBridge adds a status line to Claude Code (~/.claude/settings.json) that saves what \
                Claude Code reports after each reply on this Mac; a status line you already have keeps working. \
                Limits update when Claude Code replies, so use of Claude elsewhere shows at its next reply. Nothing \
                is sent to Anthropic or anywhere else. Devices need the “See activity” permission.
                """)
            }
        }
        .formStyle(.grouped)
        .onAppear { status = link.status }
    }

    private func change(_ action: () throws -> Void) {
        do {
            try action()
            problem = nil
        } catch {
            problem = error.localizedDescription
            Log.ui.error("Claude Code link change failed: \(error.localizedDescription, privacy: .public)")
        }
        status = link.status
        usage.linkChanged()
        Log.ui.info("Claude Code link is now \(String(describing: status), privacy: .public)")
    }
}

/// Antigravity widget: finds Google's `agy`, installs it and signs in
/// through Terminal (visible to the person), and checks the quota.
struct AntigravitySettingsView: View {
    let usage: AntigravityUsageState
    private let cli = AntigravityCLI()
    @State private var installedAt: String?
    @State private var checking = false
    @State private var summary: String?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Antigravity CLI") {
                    Text(installedAt.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? String(localized: "Not installed"))
                }
                if installedAt == nil {
                    Button("Install in Terminal…") { openInTerminal(.install) }
                } else {
                    Button("Sign In in Terminal…") { openInTerminal(.signIn) }
                }
                HStack {
                    Button("Check Now") { check() }
                        .disabled(checking || installedAt == nil)
                    if checking { ProgressView().controlSize(.small) }
                }
                if let summary { Text(summary) }
                if let problem { Text(problem).foregroundStyle(Theme.critical) }
            } footer: {
                Text("""
                Shows what’s left of your Antigravity quota (Gemini; Claude and GPT) in the Antigravity widget. \
                MacBridge uses Google’s Antigravity CLI: Install runs Google’s installer in Terminal \
                (antigravity.google/cli/install.sh, into ~/.local/bin; it may add that folder to your shell’s PATH), and \
                Sign In runs “agy login”, which opens your browser. MacBridge then runs “agy usage --json” at most \
                every 5 minutes while a device shows the widget. It never sees your Google account or sign-in. \
                Devices need the “See activity” permission.
                """)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            installedAt = cli.executable
            if let last = usage.lastRead { describe(last.result, at: last.at) }
        }
    }

    private func openInTerminal(_ task: AntigravityCLI.TerminalTask) {
        do {
            let script = try cli.terminalScript(task)
            let configuration = NSWorkspace.OpenConfiguration()
            if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: configuration)
            } else {
                NSWorkspace.shared.open(script)
            }
            problem = nil
            summary = task == .install
                ? String(localized: "Finish in Terminal, then click Sign In.")
                : String(localized: "Finish signing in in your browser, then click Check Now.")
            Log.ui.info("Opened Terminal for Antigravity (\(task == .install ? "install" : "sign in", privacy: .public))")
        } catch {
            problem = error.localizedDescription
            Log.ui.error("Couldn't open Terminal for Antigravity: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func check() {
        checking = true
        Task {
            let result = await usage.checkNow()
            checking = false
            installedAt = cli.executable
            describe(result, at: Date())
        }
    }

    private func describe(_ result: Result<AntigravityUsage, AntigravityProblem>, at date: Date) {
        switch result {
        case let .success(read):
            problem = nil
            summary = String(localized: "Signed in. \(read.groups.count) model groups read at \(date.formatted(date: .omitted, time: .shortened)).")
        case .failure(.notInstalled):
            summary = nil
            problem = String(localized: "The Antigravity CLI isn’t installed.")
        case .failure(.signedOut):
            summary = nil
            problem = String(localized: "Not signed in. Click Sign In in Terminal…")
        case let .failure(.failed(message)):
            summary = nil
            problem = message
        }
    }
}
