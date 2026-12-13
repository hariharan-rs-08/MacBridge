import AgentHost
import SwiftUI

/// UX M7: trusted networks (ADR-019).
struct SettingsView: View {
    let controller: AgentController
    @State private var editing: String?
    @State private var newLabel = ""

    var body: some View {
        Form {
            Section {
                if let networks = controller.trust?.networks, !networks.isEmpty {
                    ForEach(networks) { network in
                        HStack {
                            VStack(alignment: .leading) {
                                if editing == network.fingerprint {
                                    TextField("Name", text: $newLabel)
                                        .onSubmit {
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
                    set: { on in Task { await controller.setShareOnEveryNetwork(on) } }))
            } footer: {
                Text("Not recommended: on public networks other people could try to connect. Paired devices still need their keys.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 400)
    }

    private func detail(_ network: TrustedNetwork) -> String {
        let kind = network.interfaceType == "wifi" ? "Wi-Fi" : network.interfaceType == "ethernet" ? "Ethernet" : "Network"
        let certainty = network.certain ? "" : " · less certain (router not readable)"
        return "\(kind) · added \(network.addedAt.formatted(date: .abbreviated, time: .omitted))\(certainty)"
    }
}
