import BridgeDesign
import CompanionRenderer
import SwiftUI
import UIKit

/// How the dashboard lays out, from the width of its window (P20Windows),
/// not the device: a Stage Manager window on iPad can be iPhone-narrow.
///
/// - compact, under 600 pt: the iPhone layout, 2 columns and the bottom tab bar.
/// - regular, from 600 pt: 4 columns with top tabs (and the sidebar on iPad).
/// - wide, from 1000 pt: as regular, and the sidebar can stay open.
enum DashboardLayout: Equatable {
    case compact, regular, wide

    init(width: CGFloat) {
        self = width >= 1000 ? .wide : width >= 600 ? .regular : .compact
    }

    var isCompact: Bool { self == .compact }

    /// 2 columns, or 4 from 600 pt (1 at the largest text sizes, see `DashboardGrid`).
    var columns: Int { isCompact ? 2 : 4 }

    var spacing: CGFloat { isCompact ? Theme.Spacing.cardsCompact : Theme.Spacing.cardsRegular }

    /// The design's card height (D3): 172 pt, 212 pt from 600 pt.
    var rowHeight: CGFloat { isCompact ? 172 : 212 }
}

extension EnvironmentValues {
    @Entry var dashboardLayout: DashboardLayout = .compact
}

/// The window's sidebar, for Hide Sidebar (⌃⌘S) and for closing it when the
/// window gets narrower than 1000 pt. SwiftUI has no API to show or hide a
/// `sidebarAdaptable` sidebar, so this reaches the tab bar controller behind
/// the `TabView` (iPadOS 18's `UITabBarController.sidebar`).
@MainActor
@Observable
final class SidebarBridge {
    @ObservationIgnored private weak var controller: UITabBarController?

    var isAttached: Bool { controller != nil }

    func attach(_ controller: UITabBarController) {
        guard controller !== self.controller else { return }
        self.controller = controller
        Log.ui.debug("Sidebar: found the tab bar controller")
    }

    func setHidden(_ hidden: Bool) {
        guard let controller else {
            Log.ui.error("Sidebar: no tab bar controller to \(hidden ? "hide" : "show", privacy: .public) the sidebar")
            return
        }
        guard controller.sidebar.isHidden != hidden else { return }
        Log.ui.info("Sidebar \(hidden ? "hidden" : "shown", privacy: .public)")
        controller.sidebar.isHidden = hidden
    }

    var isHidden: Bool { controller?.sidebar.isHidden ?? true }
}

/// An empty view controller inside a tab that hands the tab bar controller
/// above it to a `SidebarBridge`.
struct SidebarProbe: UIViewControllerRepresentable {
    let bridge: SidebarBridge

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        probe.bridge = bridge
        return probe
    }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.bridge = bridge
    }

    final class Probe: UIViewController {
        weak var bridge: SidebarBridge?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            attach()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attach()
        }

        private func attach() {
            guard let bridge, let controller = tabBarController ?? Self.find(in: view.window?.rootViewController) else { return }
            bridge.attach(controller)
        }

        private static func find(in controller: UIViewController?) -> UITabBarController? {
            guard let controller else { return nil }
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children {
                if let tabs = find(in: child) { return tabs }
            }
            return find(in: controller.presentedViewController)
        }
    }
}

/// The page tab's title: the Mac's name, or the page's while the sidebar
/// shows the Mac's name (P19Activity). Also reports whether the sidebar is
/// showing, for the Show / Hide Sidebar command.
struct DashboardTitle: ViewModifier {
    let macName: String
    let pageName: String
    let sidebarShown: (Bool) -> Void
    @Environment(\.tabBarPlacement) private var placement

    func body(content: Content) -> some View {
        content
            .navigationTitle(placement == .sidebar ? pageName : macName)
            .onChange(of: placement == .sidebar, initial: true) { _, shown in sidebarShown(shown) }
    }
}
