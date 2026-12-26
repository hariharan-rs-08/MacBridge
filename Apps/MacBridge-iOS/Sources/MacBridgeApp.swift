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
    @State private var backgroundGrace = BackgroundGrace()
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
            case .active:
                // Back within the grace period: still connected, nothing to redo.
                if backgroundGrace.cancel() {
                    Log.app.notice("Back within the background grace period: connection kept")
                }
                Task { await controller.enterForeground() }
            case .background:
                // Locking the phone for a moment shouldn't drop the Mac: keep
                // the session (and the USB pipes) for a short while first.
                backgroundGrace.begin { await controller.enterBackground() }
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

/// Keeps the connection open for a short while after the app leaves the
/// screen (a lock and unlock, a quick look at another app), using a
/// background task so iOS doesn't suspend the app meanwhile. When the time
/// is up, or iOS asks for it back sooner, the session closes as before.
@MainActor
final class BackgroundGrace {
    static let duration: Duration = .seconds(25)

    private var task: UIBackgroundTaskIdentifier = .invalid
    private var timer: Task<Void, Never>?

    /// Runs `close` after `duration`, or at once when iOS ends the background time.
    func begin(close: @escaping @MainActor () async -> Void) {
        guard timer == nil else { return }
        Log.app.info("Background: keeping the connection for \(Self.duration.components.seconds, privacy: .public) s")
        task = UIApplication.shared.beginBackgroundTask(withName: "MacBridge connection grace") { [weak self] in
            Log.app.notice("Background time ended early: closing the connection now")
            self?.finish(close)
        }
        timer = Task { [weak self] in
            try? await Task.sleep(for: Self.duration)
            guard !Task.isCancelled else { return }
            Log.app.info("Background grace period over: closing the connection")
            self?.finish(close)
        }
    }

    /// Stops a running grace period; true if one was running (still connected).
    @discardableResult
    func cancel() -> Bool {
        guard let timer else { return false }
        timer.cancel()
        self.timer = nil
        endTask()
        return true
    }

    private func finish(_ close: @escaping @MainActor () async -> Void) {
        guard timer != nil else { return }
        timer?.cancel()
        timer = nil
        let ending = task
        task = .invalid
        Task {
            await close()
            if ending != .invalid { UIApplication.shared.endBackgroundTask(ending) }
        }
    }

    private func endTask() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
