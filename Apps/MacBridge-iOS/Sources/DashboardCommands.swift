import SwiftUI

/// What the Dashboard menu can do in the window in front (P19Menu): the
/// dashboard on screen publishes it with `focusedSceneValue`.
struct DashboardCommandActions {
    var editing: Bool
    /// The selected dashboard's pages, in order.
    var pages: [String]
    /// The page on screen; nil while Automations, Alerts or Settings is.
    var selectedPage: Int?
    /// Whether the sidebar shows; nil where there is no sidebar.
    var sidebarShown: Bool?
    var toggleEditing: @MainActor () -> Void
    var addWidget: @MainActor () -> Void
    var selectPage: @MainActor (Int) -> Void
    var toggleSidebar: @MainActor () -> Void
}

extension FocusedValues {
    @Entry var dashboardCommands: DashboardCommandActions?
}

/// The Dashboard menu, in the iPadOS menu bar and the ⌘ overlay (P19Menu):
/// Edit Dashboard ⌘E, Add Widget… ⇧⌘A, Previous and Next Page ⌘[ ⌘],
/// the pages ⌘1–⌘9 and Hide Sidebar ⌃⌘S.
struct DashboardCommands: Commands {
    @FocusedValue(\.dashboardCommands) private var dashboard

    var body: some Commands {
        CommandMenu("Dashboard") {
            Toggle("Edit Dashboard", isOn: Binding(get: { dashboard?.editing ?? false },
                                                  set: { _ in dashboard?.toggleEditing() }))
                .keyboardShortcut("e", modifiers: .command)
                .disabled(dashboard == nil || pages.isEmpty)
            Button("Add Widget…") { dashboard?.addWidget() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(dashboard == nil || pages.isEmpty)
            Divider()
            Button("Previous Page") { step(by: -1) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!canStep(by: -1))
            Button("Next Page") { step(by: 1) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!canStep(by: 1))
            ForEach(Array(pages.prefix(9).enumerated()), id: \.offset) { index, name in
                Toggle(name, isOn: Binding(get: { dashboard?.selectedPage == index },
                                           set: { _ in dashboard?.selectPage(index) }))
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
            Divider()
            Button(dashboard?.sidebarShown == false ? "Show Sidebar" : "Hide Sidebar") { dashboard?.toggleSidebar() }
                .keyboardShortcut("s", modifiers: [.control, .command])
                .disabled(dashboard?.sidebarShown == nil)
        }
        // The sidebar's own Show / Hide Sidebar item would take ⌃⌘S too.
        CommandGroup(replacing: .sidebar) {}
    }

    private var pages: [String] { dashboard?.pages ?? [] }

    private func canStep(by offset: Int) -> Bool {
        guard let dashboard, !dashboard.pages.isEmpty else { return false }
        guard let current = dashboard.selectedPage else { return true }
        return dashboard.pages.indices.contains(current + offset)
    }

    private func step(by offset: Int) {
        guard let dashboard, !dashboard.pages.isEmpty else { return }
        let current = dashboard.selectedPage ?? (offset > 0 ? -1 : dashboard.pages.count)
        let target = min(max(current + offset, 0), dashboard.pages.count - 1)
        dashboard.selectPage(target)
    }
}
