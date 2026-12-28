import BridgeDesign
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
    @Environment(\.isTabRoot) private var isTabRoot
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
                    AppearancePicker()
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
            .toolbar {
                if !isTabRoot { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
            }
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

// MARK: - Appearance and app colour (AppearanceSettings, D8Tints)

/// The `@AppStorage` keys RootView reads to apply the choice.
enum AppearanceKeys {
    static let appearance = "appearance"
    static let appColour = "appColour"
}

/// System Default / Light / Dark as three small previews, then the six app
/// colours. Both change the app straight away and stay on this device.
struct AppearancePicker: View {
    @AppStorage(AppearanceKeys.appearance) private var appearance: AppearanceChoice = .system
    @AppStorage(AppearanceKeys.appColour) private var colour: AppColour = .macBridge
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: Theme.Spacing.medium) {
            ForEach(AppearanceChoice.allCases) { choice in
                Button { appearance = choice } label: { tile(choice) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(choice.name))
                    .accessibilityAddTraits(appearance == choice ? .isSelected : [])
            }
        }
        .padding(.vertical, Theme.Spacing.close)
        .sensoryFeedback(.selection, trigger: appearance)

        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            LabeledContent("App Colour") {
                Text(colour.name(dark: scheme == .dark))
            }
            HStack(spacing: 0) {
                ForEach(AppColour.allCases) { option in
                    Button { colour = option } label: { swatch(option) }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text(option.name(dark: scheme == .dark)))
                        .accessibilityAddTraits(colour == option ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, Theme.Spacing.tight)
        .sensoryFeedback(.selection, trigger: colour)
    }

    /// A tiny screen in that appearance, with a ring and tick when chosen.
    private func tile(_ choice: AppearanceChoice) -> some View {
        let selected = appearance == choice
        return VStack(spacing: Theme.Spacing.related) {
            ZStack {
                switch choice {
                case .system:
                    HStack(spacing: 0) { miniScreen(dark: false); miniScreen(dark: true) }
                case .light: miniScreen(dark: false)
                case .dark: miniScreen(dark: true)
                }
            }
            .frame(height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? colour.fill : Theme.separator, lineWidth: selected ? 2.5 : 1)
            }
            Text(choice.name).font(.footnote)
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selected ? colour.fill : Theme.secondaryLabel)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func miniScreen(dark: Bool) -> some View {
        let bg = dark ? Color(hex: 0x000000) : Color(hex: 0xF2F2F7)
        let card = dark ? Color(hex: 0x1C1C1E) : Color(hex: 0xFFFFFF)
        return ZStack(alignment: .topLeading) {
            bg
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 22)
                RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 22)
            }
            .padding(Theme.Spacing.close)
        }
    }

    private func swatch(_ option: AppColour) -> some View {
        let selected = colour == option
        return ZStack {
            Circle().fill(option.fill).frame(width: 30, height: 30)
            if selected {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(option.onFill)
            }
        }
        .padding(Theme.Spacing.tight)
        .overlay { Circle().strokeBorder(selected ? option.fill : .clear, lineWidth: 2) }
        .frame(minWidth: Theme.minimumTarget, minHeight: Theme.minimumTarget)
        .contentShape(Circle())
    }
}

extension EnvironmentValues {
    /// True when a screen is an iPad sidebar tab rather than a sheet: it has
    /// no Done button then, as there is nothing to dismiss.
    @Entry var isTabRoot = false
}
