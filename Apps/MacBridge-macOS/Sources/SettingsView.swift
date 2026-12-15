import AgentCapabilities
import AgentHost
import AppKit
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
                                Text("Current").font(.caption).foregroundStyle(.green)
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
