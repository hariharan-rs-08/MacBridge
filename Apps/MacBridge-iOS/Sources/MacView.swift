import BridgeCore
import BridgeDesign
import CompanionHost
import CompanionRenderer
import SwiftUI

/// The app-wide actions in the toolbar's More menu.
struct MoreActions {
    let automations: () -> Void
    let alerts: () -> Void
    let settings: () -> Void
}

struct MoreMenu: View {
    let actions: MoreActions

    var body: some View {
        Menu("More", systemImage: "ellipsis") {
            Button("Automations", systemImage: "gearshape.2") { actions.automations() }
            Button("Alerts", systemImage: "bell") { actions.alerts() }
            Button("Settings", systemImage: "gearshape") { actions.settings() }
        }
    }
}

/// The paired Mac: its dashboards with the status line and Mac messages
/// (S07, S09, S10, S13, S14, S18), or the identity-changed (S11) and removed (S12) screens.
struct MacView: View {
    let controller: CompanionController
    let screen: CompanionController.MacScreen
    let more: MoreActions
    let scan: () -> Void
    @State private var showingUpdateHow = false
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize

    private var name: String { controller.mac?.agentName ?? String(localized: "Your Mac") }

    var body: some View {
        switch screen {
        case .identityChanged:
            // No live values behind it, and it can't be swiped away.
            Theme.background.ignoresSafeArea()
                .fullScreenCover(isPresented: .constant(true)) {
                    IdentityChangedView(macName: name, pairAgain: { leave(thenScan: true) }, remove: { leave(thenScan: false) })
                        .interactiveDismissDisabled()
                }
        case .removed:
            RemovedView(macName: name,
                        pairAgain: { Task { await controller.pairAgain(); scan() } },
                        ok: { Task { await controller.pairAgain() } })
        default:
            dashboard
        }
    }

    /// Leaves the identity-changed cover: back to Welcome, then (after the
    /// cover has gone) the scanner.
    private func leave(thenScan: Bool) {
        Log.ui.info("Identity changed: \(thenScan ? "pair again" : "remove this Mac", privacy: .public)")
        Task {
            await controller.forgetMac()
            guard thenScan else { return }
            try? await Task.sleep(for: .milliseconds(600))
            scan()
        }
    }

    private var dashboard: some View {
        DashboardView(controller: controller, connected: isConnected, title: name,
                      chip: chipState, more: more) {
            statusHeader
        } sidebarHeader: {
            sidebarHeader
        }
        .sheet(item: Binding(get: { controller.widgets.confirmationRequest },
                             set: { if $0 == nil { controller.widgets.cancelConfirmation() } })) { request in
            ConfirmActionSheet(request: request, macName: name, widgets: controller.widgets)
        }
        .sheet(isPresented: $showingUpdateHow) { RenewBuildSheet(title: "Update This App") }
        .onChange(of: controller.dashboards.notice) { _, notice in
            if let notice { AccessibilityNotification.Announcement(notice).post() }
        }
        .onChange(of: controller.widgets.lastActionError) { _, error in
            if let error { AccessibilityNotification.Announcement(error).post() }
        }
        .onChange(of: macMessage) { _, message in
            if let message { Log.ui.info("Mac message shown: \(String(describing: message), privacy: .public)") }
        }
    }

    /// Shown at the top of every dashboard page: status, the Mac message,
    /// the build expiry banner, a notice and why the last action failed.
    private var statusHeader: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.block) {
            // The status is in the navigation bar; at the largest text sizes, here.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.related) {
                    PageStatusChip(state: chipState)
                    UpdatedLine(widgets: controller.widgets)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    PageStatusChip(state: chipState)
                    UpdatedLine(widgets: controller.widgets)
                }
            }
            if let macMessage {
                MacMessageCard(kind: macMessage, macName: name) { act(on: macMessage) }
            }
            BuildExpiryBanner()
            if let notice = controller.dashboards.notice {
                NoticeCard(text: notice) { controller.dashboards.dismissNotice() }
            }
        }
    }

    /// The Mac's name and status above the iPad sidebar's pages (P19Activity).
    private var sidebarHeader: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.related) {
            Text(name)
                .font(.title2.bold())
                .foregroundStyle(Theme.label)
                .accessibilityAddTraits(.isHeader)
            // The sidebar is too narrow for the chip at the largest sizes; it stays on the page.
            if !typeSize.isAccessibilitySize {
                StatusChip(state: chipState)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Spacing.tight)
    }

    private var isConnected: Bool { if case .connected = screen { true } else { false } }

    private var chipState: StatusChip.State {
        StatusChip.state(screen, localNetworkDenied: controller.localNetworkDenied)
    }

    /// The S10 card for the current state; nil while connected or (re)connecting.
    private var macMessage: MacMessageCard.Kind? {
        if controller.localNetworkDenied, !isConnected { return .localNetworkDenied }
        switch screen {
        case .unavailable(.sleeping): return .asleep
        case .unavailable(.userSwitched): return .otherAccount
        case .unavailable(.paused): return .paused
        case .unreachable: return .offline
        case .updateNeeded(.updateCompanion): return .updateApp(device: AppEnvironment.version, mac: controller.macVersion)
        case .updateNeeded(.updateMac): return .updateMac(mac: controller.macVersion, device: AppEnvironment.version)
        case .updateNeeded(.unknown): return .updateUnknown
        default: return nil
        }
    }

    private func act(on message: MacMessageCard.Kind) {
        switch message {
        case .offline:
            Task { await controller.retry() }
        case .updateApp:
            showingUpdateHow = true
        case .localNetworkDenied:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        default:
            break
        }
    }
}

/// The status on the page, only at the largest text sizes: the navigation
/// bar's text doesn't grow there (S20ActivityAX). Elsewhere it is in the
/// bar, or under the Mac's name in the iPad sidebar (P19Activity).
private struct PageStatusChip: View {
    let state: StatusChip.State
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            StatusChip(state: state)
        }
    }
}

#if DEBUG
/// The demo dashboard (the same data as `-demo connected`).
@MainActor private func demoController(editing: Bool) -> CompanionController {
    let controller = CompanionController(dependencies: AppEnvironment.dependencies())
    controller.showForDemo(.mac(.connected(.wifi)))
    controller.widgets.loadDemo()
    controller.dashboards.loadDemo()
    controller.dashboards.editing = editing
    return controller
}

#Preview("Dashboard") {
    let controller = demoController(editing: false)
    MacView(controller: controller, screen: .connected(.wifi),
            more: MoreActions(automations: {}, alerts: {}, settings: {}), scan: {})
        .environment(AlertReadState(defaults: UserDefaults(suiteName: "preview") ?? .standard))
        .appColour(.macBridge)
}

#Preview("Dashboard, editing") {
    let controller = demoController(editing: true)
    MacView(controller: controller, screen: .connected(.wifi),
            more: MoreActions(automations: {}, alerts: {}, settings: {}), scan: {})
        .environment(AlertReadState(defaults: UserDefaults(suiteName: "preview") ?? .standard))
        .appColour(.macBridge)
}
#endif
