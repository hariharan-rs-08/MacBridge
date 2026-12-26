import CompanionHost
import CompanionRenderer
import SwiftUI
import UIKit

/// S17 Settings, opened from More.
struct SettingsView: View {
    let controller: CompanionController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsForm(info: info,
                     forget: {
                         Task { await controller.forgetMac() }
                         dismiss()
                     },
                     prepareDiagnostics: prepareDiagnostics,
                     done: { dismiss() })
    }

    private var info: SettingsForm.Info {
        SettingsForm.Info(macName: controller.mac?.agentName,
                          macVersion: controller.welcome?.agentVersion ?? controller.macVersion,
                          macOSVersion: nil,                 // the Mac doesn't send it yet
                          appVersion: SettingsForm.Info.appVersionWithBuild,
                          keyStorage: controller.keyStorage.map { $0 == .secureEnclave ? "Secure Enclave" : "Software" },
                          buildExpires: BuildExpiry.date)
    }

    private func prepareDiagnostics() async -> URL? {
        let report = await CompanionDiagnostics.report(controller, systemVersion: "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
                                                       model: AppEnvironment.modelIdentifier())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MacBridge-iPhone-diagnostics.txt")
        do {
            try report.write(to: url, atomically: true, encoding: .utf8)
            Log.ui.info("Diagnostics prepared (\(report.count, privacy: .public) characters)")
            return url
        } catch {
            Log.ui.error("Diagnostics couldn't be written: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}

/// The Settings form, from plain values (previews use it directly).
struct SettingsForm: View {
    struct Info {
        var macName: String?
        var macVersion: String?
        var macOSVersion: String?
        var appVersion: String
        var keyStorage: String?
        var buildExpires: Date?

        /// "2.0 (214)".
        static var appVersionWithBuild: String {
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            return build.map { "\(AppEnvironment.version) (\($0))" } ?? AppEnvironment.version
        }
    }

    let info: Info
    let forget: () -> Void
    let prepareDiagnostics: () async -> URL?
    let done: () -> Void
    @State private var confirmForget = false
    @State private var diagnostics: URL?
    @State private var preparing = false

    var body: some View {
        NavigationStack {
            Form {
                if let macName = info.macName {
                    Section("Mac") {
                        LabeledContent("Name", value: macName)
                        if let version = info.macVersion { LabeledContent("MacBridge", value: version) }
                        if let version = info.macOSVersion { LabeledContent("macOS", value: version) }
                        Button("Forget This Mac", role: .destructive) { confirmForget = true }
                            .foregroundStyle(Theme.critical)
                            .frame(maxWidth: .infinity)
                            .fontWeight(.semibold)
                    }
                }
                Section {
                    // The appearance and app colour pickers go here.
                    LabeledContent("Appearance", value: String(localized: "System Default"))
                        .foregroundStyle(Theme.secondaryLabel)
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("Changes buttons, charts and controls. Warnings and delete buttons keep their own colours.")
                }
                Section {
                    LabeledContent("App version", value: info.appVersion)
                    if let keyStorage = info.keyStorage { LabeledContent("Key storage", value: keyStorage) }
                    if let expires = info.buildExpires {
                        LabeledContent("Build expires", value: expires.formatted(.dateTime.day().month(.abbreviated).year()))
                    }
                } header: {
                    Text("This device")
                } footer: {
                    Text("Your pairing key never leaves this device.")
                }
                Section {
                    if let diagnostics {
                        ShareLink("Share Diagnostics", item: diagnostics)
                    } else {
                        Button {
                            preparing = true
                            Task {
                                diagnostics = await prepareDiagnostics()
                                preparing = false
                            }
                        } label: {
                            HStack {
                                Text("Prepare Diagnostics").foregroundStyle(Theme.label)
                                Spacer()
                                if preparing {
                                    ProgressView()
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(Theme.secondaryLabel)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .disabled(preparing)
                    }
                } footer: {
                    Text("You can read the file before you share it.")
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
            .alert(Text("Forget \(info.macName ?? String(localized: "this Mac"))?"), isPresented: $confirmForget) {
                Button("Cancel", role: .cancel) {}
                Button("Forget", role: .destructive, action: forget)
            } message: {
                Text("This removes its dashboards from this device. To connect again, pair from the Mac.")
            }
        }
    }
}

#Preview("Settings") {
    SettingsForm(info: .init(macName: "Studio Mac", macVersion: "2.0", macOSVersion: "27.1", appVersion: "2.0 (214)",
                             keyStorage: "Secure Enclave", buildExpires: .now.addingTimeInterval(5 * 86_400)),
                 forget: {}, prepareDiagnostics: { nil }, done: {})
        .appColour(.macBridge)
}
