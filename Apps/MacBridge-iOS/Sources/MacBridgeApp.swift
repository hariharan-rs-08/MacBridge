import CompanionHost
import CompanionSession
import Network
import SwiftUI
import UIKit

/// Universal iPhone/iPad companion (ADR-020): native flows for pairing and
/// connection (UX I1–I8); widgets come from the Mac.
@main
struct MacBridgeApp: App {
    @State private var controller = CompanionController(dependencies: AppEnvironment.dependencies())
    @Environment(\.scenePhase) private var scenePhase
    @State private var pathMonitor = PathWatcher()
    /// The animated splash runs once per cold launch, never in demo mode.
    @State private var showsSplash = AppEnvironment.demoScreen == nil
    /// The app settles from 95% as the splash opens (Splash board, sp-app).
    @State private var appScale: CGFloat = AppEnvironment.demoScreen == nil ? 0.95 : 1

    var body: some Scene {
        WindowGroup {
            RootView(controller: controller, acceptsExternalLinks: AppEnvironment.demoScreen == nil)
                .task {
                    Log.app.notice("MacBridge \(AppEnvironment.version, privacy: .public) launched on \(UIDevice.current.systemName, privacy: .public) \(UIDevice.current.systemVersion, privacy: .public) (\(AppEnvironment.modelIdentifier(), privacy: .public))")
                    if let demo = AppEnvironment.demoScreen {
                        Log.app.notice("Demo mode: \(String(describing: demo), privacy: .public)")
                        controller.showForDemo(demo)
                        if case .mac = demo {
                            controller.widgets.loadDemo()
                            controller.dashboards.loadDemo()
                        }
                        return
                    }
                    await controller.launch()
                    pathMonitor.start { Task { await controller.networkChanged() } }
                }
                .scaleEffect(appScale)
                .overlay {
                    // A development build past its profile's expiry date: no way past it (S18).
                    if BuildExpiry.hasExpired, AppEnvironment.demoScreen == nil { BuildExpiredView() }
                }
                .overlay {
                    if showsSplash {
                        SplashView(onReveal: { animated in
                            if animated {
                                withAnimation(.linear(duration: SplashTiming.end - SplashTiming.reveal)) { appScale = 1 }
                            } else {
                                appScale = 1
                            }
                        }, onFinished: {
                            showsSplash = false
                        })
                    }
                }
        }
        .commands { DashboardCommands() }
        .onChange(of: scenePhase) { _, phase in
            Log.app.notice("Scene phase: \(String(describing: phase), privacy: .public)")
            guard AppEnvironment.demoScreen == nil else { return }
            switch phase {
            case .active: Task { await controller.enterForeground() }
            case .background: Task { await controller.enterBackground() }
            default: break
            }
        }
    }
}

/// The real device's dependencies, and the demo hook for screenshots.
enum AppEnvironment {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    @MainActor
    static func dependencies() -> CompanionController.Dependencies {
        let name = UIDevice.current.name
        return CompanionController.Dependencies(
            macs: KeychainPairedMacStore(),
            identity: { try await DeviceIdentityProvider().loadOrCreate(commonName: "MacBridge \(name)") },
            device: DeviceInfo(name: name, platform: UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS",
                               model: modelIdentifier()),
            appVersion: version,
            discovery: demoScreen == nil,
            usb: demoScreen == nil)
    }

    static func modelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// `-demo <name>`: shows one screen with sample data (screenshots, UI tests).
    static var demoScreen: CompanionController.Screen? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-demo"), index + 1 < arguments.count else { return nil }
        return switch arguments[index + 1] {
        case "welcome": .welcome
        case "awaiting": .pairing(.awaitingApproval(macName: "Studio Mac", code: "482913", deadline: .now.addingTimeInterval(108)))
        case "problem": .pairingProblem(.rejected)
        case "connected": .mac(.connected(.wifi))
        case "reconnecting": .mac(.reconnecting)
        case "asleep": .mac(.unavailable(.sleeping))
        case "unreachable": .mac(.unreachable)
        case "update": .mac(.updateNeeded(.updateCompanion))
        case "identity": .mac(.identityChanged)
        case "removed": .mac(.removed)
        default: nil
        }
    }
}

/// Network path changes skip the reconnect wait (docs 4.6).
final class PathWatcher: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private var last: NWPath.Status?

    func start(_ changed: @escaping @Sendable () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if path.status != self.last {
                let interfaces = path.availableInterfaces.map { "\($0.type)" }.joined(separator: ", ")
                let reason = path.status == .satisfied ? "" : ", reason \(path.unsatisfiedReason)"
                Log.app.info("Network path: \(String(describing: path.status), privacy: .public) via [\(interfaces, privacy: .public)]\(reason, privacy: .public)")
            }
            if self.last != nil, path.status == .satisfied { changed() }
            self.last = path.status
        }
        monitor.start(queue: DispatchQueue(label: "macbridge.path"))
    }
}
