import AgentHost
import AgentRuntime
import AgentServer
import BridgeDesign
import BridgeProtocol
import ServiceManagement
import SwiftUI

/// UX M1.
struct WelcomeView: View {
    let controller: AgentController
    let done: (_ pairNow: Bool) -> Void
    @State private var openAtLogin = true

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.margin) {
            Label("Welcome to MacBridge", systemImage: "laptopcomputer.and.iphone")
                .font(.title2.bold())
            Text("See and control this Mac from your iPhone or iPad, on your own network. Nothing goes through the internet or a MacBridge server.")
            Toggle("Open MacBridge when I log in", isOn: $openAtLogin)
            Text("Next you'll pair a device. macOS will ask whether MacBridge may use the local network: choose Allow.")
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Not Now") { finish(pairNow: false) }
                Button("Pair a Device") { finish(pairNow: true) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.section)
        .frame(width: 460)
    }

    private func finish(pairNow: Bool) {
        LoginItem.set(openAtLogin)
        done(pairNow)
    }
}

enum LoginItem {
    static func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            Log.app.info("Open at login \(enabled ? "on" : "off", privacy: .public)")
        } catch {
            // Shown in Settings later; not worth interrupting onboarding.
            Log.app.error("Couldn't turn open at login \(enabled ? "on" : "off", privacy: .public): \(String(describing: error), privacy: .public)")
        }
    }
}

/// UX M3.
struct PairingView: View {
    let controller: AgentController
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(spacing: Theme.Spacing.margin) {
            if let window = controller.pairing {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack {
                        Text("Pair a device").font(.title3.bold())
                        Spacer()
                        Text(remaining(window.expiresAt, now: context.date))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                if let image = QRCode.image(for: window.link) {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 220, height: 220)
                        .accessibilityLabel("Pairing code")
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.close) {
                    Text("1. Open MacBridge on your iPhone or iPad and tap Scan.")
                    Text("2. Check that both screens show the same 6-digit code.")
                }
                Text("This code works once and expires in 5 minutes.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    // Decision log: devices without a camera paste this link.
                    Button(copied ? "Copied" : "Copy Pairing Link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(window.link, forType: .string)
                        Log.ui.info("Pairing link copied")
                        copied = true
                    }
                    Spacer()
                    Button("Cancel") { close() }
                }
            } else if let problem = controller.pairingProblem {
                Text(problem)
                Button("Try Again") {
                    Log.ui.info("Pairing: Try Again")
                    Task { await controller.beginPairing() }
                }
            } else {
                Text("This code has expired, or was used.")
                Button("New Code") {
                    copied = false
                    Log.ui.info("Pairing: New Code")
                    Task { await controller.beginPairing() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.section)
        .frame(width: 380)
        .task { if controller.pairing == nil { await controller.beginPairing() } }
    }

    private func remaining(_ end: Date, now: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// UX M4.
struct ApprovalView: View {
    let approval: PendingApproval
    let controller: AgentController
    let close: () -> Void

    var body: some View {
        if approval.overUSB { cable } else { withCode }
    }

    /// Over the USB cable there is no code to compare: the device is the one
    /// plugged in (the Mac knows from the connection, not from the device).
    private var cable: some View {
        VStack(spacing: Theme.Spacing.margin) {
            Image(systemName: "cable.connector")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Allow this device?").font(.title3.bold())
            VStack(spacing: Theme.Spacing.tight) {
                Text(approval.deviceName).font(.headline)
                Text("\(approval.model) · \(approval.platform) · Connected by cable").foregroundStyle(.secondary)
            }
            Text("It will be able to see this Mac's activity. You can give it more permissions later.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            HStack {
                Button("Don’t Allow") {
                    Log.ui.notice("Pairing approval \(approval.id.uuidString, privacy: .public) (USB): not allowed")
                    Task { await controller.reject(approval.id) }
                    close()
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Allow") {
                    Log.ui.notice("Pairing approval \(approval.id.uuidString, privacy: .public) (USB): allowed")
                    Task { await controller.approve(approval.id) }
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.section)
        .frame(width: 380)
    }

    private var withCode: some View {
        VStack(spacing: Theme.Spacing.margin) {
            Text("Allow “\(approval.deviceName)” to connect?").font(.title3.bold())
            Text("\(approval.model) · \(approval.platform)").foregroundStyle(.secondary)
            Text("Check this code matches your device:")
            Text(spaced(approval.comparisonCode))
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .accessibilityLabel(approval.comparisonCode.map(String.init).joined(separator: " "))
            Text("It will be able to see this Mac's activity. You can give it more permissions later.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            HStack {
                Button("Codes Don't Match") {
                    Log.ui.notice("Pairing approval \(approval.id.uuidString, privacy: .public): codes don't match")
                    Task { await controller.reject(approval.id) }
                    close()
                }
                Spacer()
                Button("Allow") {
                    Log.ui.notice("Pairing approval \(approval.id.uuidString, privacy: .public): allowed")
                    Task { await controller.approve(approval.id) }
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.section)
        .frame(width: 380)
    }

    private func spaced(_ code: String) -> String {
        code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code
    }
}

/// UX M5.
struct DevicesView: View {
    let controller: AgentController
    @State private var confirmRemove: AgentController.DeviceRow?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            if controller.identityRenewed {
                notice("This Mac's identity was renewed because its hardware changed. Pair your devices again.") {
                    Log.ui.info("Identity renewal acknowledged")
                    controller.acknowledgeIdentityRenewal()
                }
            }
            if let problem = controller.storeProblem {
                notice("\(problem) Pair your devices again.") {
                    Log.ui.notice("Store problem acknowledged; starting a fresh device list")
                    Task { await controller.startFreshDeviceList() }
                }
            }
            if controller.devices.isEmpty {
                ContentUnavailableView("No Devices", systemImage: "iphone",
                                       description: Text("Choose Pair a Device in the menu to add one."))
            } else {
                List(controller.devices) { row in
                    DeviceRowView(row: row, controller: controller) { confirmRemove = row }
                }
            }
        }
        .padding(Theme.Spacing.margin)
        .frame(width: 520, height: 420)
        .task { await controller.refreshDevices() }
        .confirmationDialog("Remove “\(confirmRemove?.record.name ?? "")”?", isPresented: .init(
            get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } })) {
            Button("Remove", role: .destructive) {
                if let row = confirmRemove {
                    Log.ui.notice("Device \(row.id.uuidString, privacy: .public) removed (revoked) from Devices")
                    Task { await controller.remove(row.id) }
                }
            }
        } message: {
            Text("It disconnects now and must be paired again to come back.")
        }
    }

    private func notice(_ text: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            Text(text)
            Spacer()
            Button("OK", action: action)
        }
        .padding(Theme.Spacing.row)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: Theme.Radius.small))
    }
}

/// Plain-language permission groups (requirements 2.4, UX M5).
enum PermissionGroups {
    static let all: [(PermissionID, String)] = [
        (.metricsRead, "See activity"),
        (.applicationsLaunch, "Launch apps"),
        (.mediaControl, "Media and Bluetooth control"),
        (.shortcutsExecute, "Run Shortcuts"),
        (.processesSignal, "Quit apps and stop servers (asks on the device)"),
        (.developerStatusRead, "See developer status and servers"),
        (.developerControl, "Control simulators"),
        (.systemPower, "Lock and wake the Mac"),
    ]

    static func title(_ permission: PermissionID) -> String {
        all.first { $0.0 == permission }?.1 ?? permission.rawValue
    }
}

/// A device asks for a permission (docs 6.6).
struct GrantRequestView: View {
    let request: GrantRequestEvent
    let controller: AgentController
    let close: () -> Void

    var body: some View {
        let device = controller.devices.first { $0.id == request.deviceID }?.record.name ?? "A device"
        VStack(spacing: Theme.Spacing.margin) {
            Text("“\(device)” asks for “\(PermissionGroups.title(request.permission))”").font(.title3.bold())
                .multilineTextAlignment(.center)
            Text("You can change this later in Devices.").foregroundStyle(.secondary)
            HStack {
                Button("Deny") {
                    Log.ui.notice("Permission request \(request.id.uuidString, privacy: .public) for \(request.permission.rawValue, privacy: .public) denied")
                    Task { await controller.answer(request, allow: false) }
                    close()
                }
                Spacer()
                Button("Allow") {
                    Log.ui.notice("Permission request \(request.id.uuidString, privacy: .public) for \(request.permission.rawValue, privacy: .public) allowed")
                    Task { await controller.answer(request, allow: true) }
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.Spacing.section)
        .frame(width: 380)
    }
}

/// FR-14: the audit log, newest first.
struct AuditLogView: View {
    let controller: AgentController
    @State private var entries: [AuditEntry] = []

    var body: some View {
        Table(entries) {
            TableColumn("Time") { Text($0.time.formatted(date: .abbreviated, time: .standard)) }.width(160)
            TableColumn("Who") { Text($0.principal.hasPrefix("device:") ? deviceName($0.principal) : "This Mac") }.width(120)
            TableColumn("What") { Text($0.op.rawValue) }
            TableColumn("Result") { Text($0.outcome) }.width(150)
            TableColumn("Detail") { Text($0.detail ?? "") }
        }
        .frame(width: 760, height: 420)
        .task { entries = await controller.auditEntries() }
    }

    private func deviceName(_ principal: String) -> String {
        let id = UUID(uuidString: String(principal.dropFirst("device:".count)))
        return controller.devices.first { $0.id == id }?.record.name ?? "Removed device"
    }
}

extension AuditEntry: @retroactive Identifiable {
    public var id: String { "\(time.timeIntervalSince1970)-\(op.rawValue)-\(principal)-\(outcome)" }
}

struct DeviceRowView: View {
    let row: AgentController.DeviceRow
    let controller: AgentController
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.close) {
            HStack {
                Text(row.record.name).font(.headline)
                Spacer()
                Text(row.connected ? "Connected" : "Not connected")
                    .foregroundStyle(row.connected ? .green : .secondary)
            }
            Text("\(row.record.model) · Paired \(row.record.pairedAt.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
                ForEach(PermissionGroups.all, id: \.0) { permission, title in
                    Toggle(title, isOn: Binding(
                        get: { row.record.grants.contains(permission) },
                        set: { granted in
                            Log.ui.notice("Device \(row.id.uuidString, privacy: .public): \(permission.rawValue, privacy: .public) \(granted ? "granted" : "revoked", privacy: .public)")
                            Task { await controller.setGrant(permission, granted, for: row.id) }
                        }))
                }
            }
            HStack {
                Spacer()
                Button("Remove…", role: .destructive, action: remove)
            }
        }
        .padding(.vertical, Theme.Spacing.close)
    }
}
