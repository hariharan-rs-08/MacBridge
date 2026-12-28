import BridgeCore
import BridgeDiscovery
import BridgeProtocol
import BridgeSecurity
import CompanionRenderer
import CompanionSession
import CompanionStore
import Foundation
import Network
import Observation
import os

/// The companion app's model (UX I1–I8): pairing, the live session with the
/// paired Mac, discovery, and which screen to show.
@MainActor
@Observable
public final class CompanionController {
    /// What the app shows.
    public enum Screen: Equatable, Sendable {
        case welcome                                  // I1: no Mac paired
        case pairing(PairingPhase)                    // I3
        case pairingProblem(PairingProblem)           // I4
        case mac(MacScreen)                           // I5–I8
    }

    public enum PairingPhase: Equatable, Sendable {
        case connecting(macName: String)
        case awaitingApproval(macName: String, code: String, deadline: Date)
    }

    /// I4, in the words of the UX draft.
    public enum PairingProblem: Equatable, Sendable {
        case notAPairingCode
        case expired
        case rejected
        case wrongMac
        case addressNotAllowed
        case unreachable(macName: String)
        /// Pairing over USB: the cable connection to the Mac went away.
        case cableLost(macName: String)
        case rateLimited
        case other(String)

        /// The problem in one line (logs and tests).
        public var message: String {
            [title, detail].compactMap { $0 }.joined(separator: " ")
        }

        /// The first sentence, shown as the screen's title.
        public var title: String {
            switch self {
            case .notAPairingCode: String(localized: "That isn’t a MacBridge pairing code.", bundle: .module)
            case .expired: String(localized: "This code has expired.", bundle: .module)
            case .rejected: String(localized: "The Mac didn’t allow this device.", bundle: .module)
            case .wrongMac: String(localized: "Couldn’t verify this Mac.", bundle: .module)
            case .addressNotAllowed: String(localized: "This code can’t be used.", bundle: .module)
            case let .unreachable(name): String(localized: "Couldn’t reach \(name).", bundle: .module)
            case let .cableLost(name): String(localized: "Lost the cable connection to \(name).", bundle: .module)
            case .rateLimited: String(localized: "Too many attempts.", bundle: .module)
            case .other: String(localized: "Couldn’t pair.", bundle: .module)
            }
        }

        /// The line below the title, if there is one.
        public var detail: String? {
            switch self {
            case .notAPairingCode, .rejected: nil
            case .expired: String(localized: "Ask the Mac for a new one.", bundle: .module)
            case .wrongMac: String(localized: "Make sure you scanned the code on your own Mac’s screen.", bundle: .module)
            case .addressNotAllowed: String(localized: "It points outside your local network.", bundle: .module)
            case .unreachable: String(localized: "Make sure this device is on the same network as the Mac.", bundle: .module)
            case .cableLost: String(localized: "Check the cable, keep MacBridge open on both devices, and try again.", bundle: .module)
            case .rateLimited: String(localized: "Wait a minute, then scan a new code.", bundle: .module)
            case let .other(text): text
            }
        }

        /// SF Symbol for the problem screen.
        public var symbol: String {
            switch self {
            case .notAPairingCode: "qrcode"
            case .expired: "clock.badge.exclamationmark"
            case .rejected: "desktopcomputer.trianglebadge.exclamationmark"
            case .wrongMac: "exclamationmark.shield"
            case .addressNotAllowed: "network.slash"
            case .unreachable: "wifi.exclamationmark"
            case .cableLost: "cable.connector.slash"
            case .rateLimited: "hourglass"
            case .other: "exclamationmark.triangle"
            }
        }
    }

    /// I5–I8 for the paired Mac.
    public enum MacScreen: Equatable, Sendable {
        case connecting
        case connected(TransportKind)
        case reconnecting
        case unavailable(UnavailableReason)           // I6
        case unreachable                              // I6 Failed(unreachable)
        case updateNeeded(UpdateAdvice)               // I6 Failed(versionUnsupported)
        case identityChanged                          // I7
        case removed                                  // I8
        case backgrounded
    }

    public struct Dependencies: Sendable {
        public var macs: any PairedMacStore
        public var identity: @Sendable () async throws -> DeviceIdentity
        public var device: DeviceInfo
        public var appVersion: String
        public var clock: any BridgeClock
        public var policy: BackoffPolicy
        public var settings: CompanionSession.Settings
        public var registry: OperationRegistry
        public var discovery: Bool
        /// The protocol range this build speaks (tests vary it, docs 4.16).
        public var protocolVersions = VersionRange(ProtocolVersion.supported)
        public var cache = CompanionCache()
        /// Whether to run the USB link (off in tests; on in the app).
        public var usb = false

        public init(macs: any PairedMacStore, identity: @escaping @Sendable () async throws -> DeviceIdentity, device: DeviceInfo,
                    appVersion: String, clock: any BridgeClock = SystemClock(), policy: BackoffPolicy = .standard,
                    settings: CompanionSession.Settings = .init(), registry: OperationRegistry = .v1, discovery: Bool = true,
                    usb: Bool = false) {
            self.usb = usb
            self.macs = macs
            self.identity = identity
            self.device = device
            self.appVersion = appVersion
            self.clock = clock
            self.policy = policy
            self.settings = settings
            self.registry = registry
            self.discovery = discovery
        }
    }

    public private(set) var screen: Screen = .welcome
    public private(set) var mac: PairedMac?
    public private(set) var welcome: Welcome?
    public private(set) var localNetworkDenied = false
    /// A Mac on the USB cable that offers pairing (this iPhone isn't paired).
    public private(set) var macOnCable: USBLink.MacOnCable?
    /// Macs seen on Bonjour right now (I1 hint, "Paired" marks).
    public private(set) var nearby: [DiscoveredMac] = []
    public private(set) var keyStorage: KeyStorage?
    /// The Mac app's version, when it refused an incompatible hello.
    public private(set) var macVersion: String?
    public private(set) var session: CompanionSession?
    /// Recent connection states, for the diagnostics export.
    public private(set) var history: [String] = []
    /// The dashboard's widgets and values (ADR-020).
    public let widgets = LiveWidgets()
    /// The Mac's dashboards (docs 4.10).
    public let dashboards: DashboardsModel
    /// The Mac's automations and alerts (FR-10, FR-11).
    public let automations = AutomationsModel()
    /// USB to the paired Mac (ADR-016); listens only in the foreground.
    public let usb: USBLink
    private let usbPairing = PairingBox()

    public let dependencies: Dependencies
    private var identity: DeviceIdentity?
    private var stateTask: Task<Void, Never>?
    private var pairingTask: Task<Void, Never>?
    private var browser: MacBrowser?
    /// False until `launch()` returns, so a link opened at cold start is not
    /// replaced by the welcome screen.
    private var didLaunch = false
    private var pendingLink: String?
    private var browserTask: Task<Void, Never>?
    private var cableTask: Task<Void, Never>?

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
        dashboards = DashboardsModel(cache: dependencies.cache)
        widgets.cache = dependencies.cache
        let box = usbPairing
        usb = USBLink { box.get() }
        let widgets = self.widgets
        dashboards.onPlacedWidgets = { widgets.placedWidgets = $0 }
    }

    // MARK: - Life cycle

    /// Loads the paired Mac (if any) and connects. A pairing link that arrived
    /// first (`open`) is applied at the end, so it wins over the welcome screen.
    public func launch() async {
        Log.controller.notice("Launch (discovery \(self.dependencies.discovery ? "on" : "off", privacy: .public), USB \(self.dependencies.usb ? "on" : "off", privacy: .public), pairing link waiting: \(self.pendingLink != nil, privacy: .public))")
        if dependencies.discovery { startBrowsing() }
        watchCable()
        // Listen for the Mac's USB pipes from the start, paired or not:
        // onChange(of: scenePhase) doesn't report the first .active, so
        // enterForeground() can't be relied on at a cold launch. Unpaired,
        // this is what lets the Mac offer pairing over the cable.
        if dependencies.usb { _ = await usb.start() }
        if pendingLink == nil, let saved = try? dependencies.macs.all().first {   // the store logs a failure
            Log.controller.info("Launch: paired Mac \(saved.agentID, privacy: .public) found; connecting")
            await connect(to: saved)
        } else if pendingLink == nil {
            Log.controller.info("Launch: no paired Mac; showing welcome")
            screen = .welcome
        }
        didLaunch = true
        if let link = pendingLink {
            Log.controller.info("Launch: applying the pairing link opened at start")
            pendingLink = nil
            handleScanned(link)
        }
    }

    /// A `macbridge://` link opened by the system (Camera, a tap). Other schemes are ignored.
    public func open(_ url: URL) {
        guard url.scheme?.lowercased() == PairingPayload.scheme else {
            Log.controller.info("Ignored a URL with scheme \(url.scheme ?? "none", privacy: .public)")
            return
        }
        if didLaunch {
            Log.pairing.info("Pairing link opened")
            handleScanned(url.absoluteString)
        } else {
            Log.pairing.info("Pairing link opened before launch finished: applying it after launch")
            pendingLink = url.absoluteString
        }
    }

    public func enterBackground() async {
        Log.controller.info("Entering background: pausing the session, stopping USB")
        await session?.enterBackground()
        await usb.stop()
    }

    public func enterForeground() async {
        Log.controller.info("Entering foreground (session: \(self.session != nil, privacy: .public), Local Network denied: \(self.localNetworkDenied, privacy: .public))")
        if dependencies.usb { _ = await usb.start() }
        await session?.enterForeground()
        if localNetworkDenied { restartBrowsing() }
    }

    public func networkChanged() async {
        Log.controller.info("Network changed (session: \(self.session != nil, privacy: .public))")
        await session?.networkChanged()
    }

    public func retry() async {
        Log.controller.info("Retry tapped")
        await session?.retry()
    }

    // MARK: - Pairing (I1, I3, I4)

    /// The scanner read a code, or the user pasted a link.
    public func handleScanned(_ text: String) {
        let payload: PairingPayload
        do {
            payload = try PairingPayload.parse(text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            Log.pairing.error("Pairing link rejected: \(String(describing: error), privacy: .public)")
            screen = .pairingProblem(error == .tooManyHosts || Self.isAddressRefusal(error) ? .addressNotAllowed : .notAPairingCode)
            return
        }
        Log.pairing.notice("Pairing link parsed: \(payload.hosts.count, privacy: .public) address(es) [\(payload.hosts.joined(separator: ", "), privacy: .public)], port \(payload.port, privacy: .public), agent \(payload.agentID, privacy: .public)")
        if pairingTask != nil { Log.pairing.info("Cancelling the earlier pairing attempt") }
        pairingTask?.cancel()
        screen = .pairing(.connecting(macName: payload.macName))
        pairingTask = Task { await pair(payload) }
    }

    // MARK: - Pairing over the USB cable (docs 7.4)

    private func watchCable() {
        guard cableTask == nil else { return }
        let usb = self.usb
        cableTask = Task { [weak self] in
            for await mac in usb.macsOnCable {
                guard let self else { return }
                if mac != self.macOnCable {
                    Log.pairing.info("Mac on the cable that can pair: \(mac?.agentID.uuidString ?? "none", privacy: .public)")
                }
                self.macOnCable = mac
            }
        }
    }

    /// "Pair over USB": the Mac on the cable sends the pairing link through
    /// the pipe; the rest (TLS pin, comparison code, approval on the Mac) is
    /// the same as pairing over Wi-Fi.
    public func pairOverUSB() {
        guard let cable = macOnCable else {
            Log.pairing.error("Pair over USB tapped, but no Mac is on the cable")
            return
        }
        Log.pairing.notice("Pairing over USB with \(cable.agentID.uuidString, privacy: .public)")
        if pairingTask != nil { Log.pairing.info("Cancelling the earlier pairing attempt") }
        pairingTask?.cancel()
        screen = .pairing(.connecting(macName: cable.name))
        let usb = self.usb
        let device = dependencies.device
        pairingTask = Task {
            await runPairing(macName: cable.name, overUSB: true) { identity, onCode throws(PairingError) in
                guard let (payload, splice) = await usb.requestPairing() else { throw .unreachable }
                return try await PairingClient.pair(payload: payload, over: splice, identity: identity.identity,
                                                     device: device, connectTimeout: 15, onComparisonCode: onCode)
            }
        }
    }

    /// Screenshots and UI tests: show a screen with a sample Mac, no network.
    public func showForDemo(_ screen: Screen, macName: String = "Studio Mac") {
        if case .mac = screen {
            mac = PairedMac(agentID: UUID(), agentName: macName, agentPin: SPKIPin(digest: Data(count: 32)),
                            hosts: [], port: 47800, deviceID: UUID(), grants: [], usbLinkKey: Data())
        }
        self.screen = screen
    }

    /// Tests feed a parsed link pointed at loopback, which a real link can't carry (FR-02).
    public func handleScannedPayloadForTesting(_ payload: PairingPayload) {
        pairingTask?.cancel()
        screen = .pairing(.connecting(macName: payload.macName))
        pairingTask = Task { await pair(payload) }
    }

    private static func isAddressRefusal(_ error: PairingPayload.Refusal) -> Bool {
        if case .addressNotAllowed = error { return true }
        return false
    }

    private func pair(_ payload: PairingPayload) async {
        let device = dependencies.device
        let onWaiting: @Sendable (NWError) -> Void = { [weak self] error in
            Task { @MainActor in
                // Stay connected: Allow can still make a waiting connection ready.
                if MacBrowser.isPolicyDenied(error) {
                    Log.pairing.error("Pairing connection is waiting: Local Network access denied (\(String(describing: error), privacy: .public))")
                    self?.localNetworkDenied = true
                }
            }
        }
        await runPairing(macName: payload.macName, overUSB: false) { identity, onCode throws(PairingError) in
            try await PairingClient.pair(payload: payload, identity: identity.identity, device: device,
                                         connectTimeout: 30, onWaiting: onWaiting, onComparisonCode: onCode)
        }
    }

    /// The common part of pairing over Wi-Fi (QR code) and over USB.
    private func runPairing(
        macName: String, overUSB: Bool,
        _ attempt: (DeviceIdentity, @escaping @Sendable (String) -> Void) async throws(PairingError) -> PairedMac
    ) async {
        do {
            let identity = try await loadIdentity()
            let onCode: @Sendable (String) -> Void = { [weak self] code in
                Task { @MainActor in
                    guard let self, case .pairing = self.screen else {
                        Log.pairing.info("Comparison code arrived after pairing was left; ignored")
                        return
                    }
                    Log.pairing.info("Showing the comparison code; waiting for approval on the Mac")
                    self.screen = .pairing(.awaitingApproval(macName: macName, code: code,
                                                             deadline: Date().addingTimeInterval(120)))
                }
            }
            let mac = try await attempt(identity, onCode)
            guard !Task.isCancelled else {
                Log.pairing.info("Paired, but the attempt was cancelled; not saving")
                return
            }
            Log.pairing.notice("Paired with agent \(mac.agentID, privacy: .public) over \(overUSB ? "USB" : "Wi-Fi", privacy: .public); saving and connecting")
            if !overUSB { localNetworkDenied = false }
            // One Mac at a time in Phase 1: pairing again replaces the old one.
            if let old = self.mac, old.agentID != mac.agentID {
                Log.pairing.info("Replacing the previously paired Mac \(old.agentID, privacy: .public)")
                try? dependencies.macs.delete(agentID: old.agentID)   // the store logs a failure
            }
            try dependencies.macs.save(mac)
            await connect(to: mac)
        } catch let error as PairingError {
            guard !Task.isCancelled else {
                Log.pairing.info("Pairing cancelled (it ended with \(String(describing: error), privacy: .public))")
                return
            }
            var problem = Self.problem(for: error, macName: macName)
            if overUSB, error == .unreachable { problem = .cableLost(macName: macName) }
            Log.pairing.error("Pairing failed: \(String(describing: error), privacy: .public); showing: \(problem.message)")
            screen = .pairingProblem(problem)
        } catch {
            guard !Task.isCancelled else { return }
            Log.pairing.error("Pairing failed before connecting: \(String(describing: error), privacy: .public)")
            screen = .pairingProblem(.other(String(localized: "Pairing failed: \(error.localizedDescription)", bundle: .module)))
        }
    }

    public func cancelPairing() {
        Log.pairing.info("Pairing cancelled by the user")
        pairingTask?.cancel()
        pairingTask = nil
        screen = mac.map { _ in .mac(.connecting) } ?? .welcome
        if mac != nil { Task { await refreshScreen() } }
    }

    /// "Scan again" after a problem.
    public func dismissProblem() {
        screen = mac == nil ? .welcome : screen
        if mac != nil { Task { await refreshScreen() } }
    }

    static func problem(for error: PairingError, macName: String) -> PairingProblem {
        switch error {
        case .unreachable: .unreachable(macName: macName)
        case .wrongMac: .wrongMac
        case .timedOut: .expired
        case let .refused(code):
            switch code {
            case .pairCodeExpired, .pairCodeInvalid: .expired
            case .pairRejected: .rejected
            case .pairKeyMismatch: .wrongMac
            case .rateLimited: .rateLimited
            default: .other(String(localized: "The Mac refused: \(code.rawValue)", bundle: .module))
            }
        case let .protocolFailure(detail): .other(String(localized: "Something went wrong while pairing (\(detail)).", bundle: .module))
        }
    }

    // MARK: - The paired Mac (I5–I8)

    private func connect(to mac: PairedMac) async {
        Log.controller.info("Connecting to paired Mac \(mac.agentID, privacy: .public) (\(mac.hosts.count, privacy: .public) address(es) [\(mac.hosts.joined(separator: ", "), privacy: .public)], port \(mac.port, privacy: .public))")
        await session?.disconnect()
        if let old = self.mac, old.agentID != mac.agentID {
            // Another Mac: its dashboards and automations aren't this one's.
            dashboards.reset()
            automations.reset()
        }
        widgets.reset()
        widgets.macName = mac.agentName
        let cached = await dependencies.cache.load(mac.agentID)
        widgets.showCached(cached, for: mac.agentID)
        dashboards.showCached(cached, for: mac.agentID)
        stateTask?.cancel()
        self.mac = mac
        do {
            let identity = try await loadIdentity()
            usbPairing.set(USBLink.Pairing(agentID: mac.agentID, deviceID: mac.deviceID, key: mac.usbLinkKey))
            await usb.clearPairingOffers()          // paired: pipes now authenticate
            if dependencies.usb { _ = await usb.start() }
            let session = CompanionSession(mac: mac, identity: identity.identity, hello: hello(), clock: dependencies.clock,
                                           policy: dependencies.policy, settings: dependencies.settings,
                                           registry: dependencies.registry, usb: dependencies.usb ? usb : nil)
            self.session = session
            screen = .mac(.connecting)
            stateTask = Task { [weak self] in
                for await state in session.states { await self?.sessionChanged(state) }
            }
            if let found = nearby.first(where: { $0.advert.agentID == mac.agentID }) {
                await session.discovered(found.endpoint)
            }
            await session.start()
        } catch {
            Log.controller.error("Can't connect: this device's key isn't available: \(String(describing: error), privacy: .public)")
            screen = .pairingProblem(.other(String(localized: "This device’s key isn’t available: \(error.localizedDescription)", bundle: .module)))
        }
    }

    private func sessionChanged(_ state: ConnectionState) async {
        history.append("\(Date().formatted(.iso8601)) \(state)")
        Log.controller.info("connection: \(String(describing: state), privacy: .public)")
        if history.count > 200 { history.removeFirst(history.count - 200) }
        if case .connected = state, let session {
            welcome = await session.welcome
            if let welcome {
                await widgets.connected(to: session, capabilities: welcome.capabilities)
                dashboards.connected(to: session, agentID: welcome.agentID)
                if let mac { automations.connected(to: session, deviceID: mac.deviceID) }
            }
        }
        if state == .unpaired, let mac {
            // The Mac removed this device: its credentials are useless now.
            Log.controller.notice("The Mac removed this device: deleting its credentials")
            try? dependencies.macs.delete(agentID: mac.agentID)   // the store logs a failure
        }
        if case .pairing = screen { return }
        if case .pairingProblem = screen { return }
        if state == .failed(.versionUnsupported), let refusal = await session?.versionRefusal {
            let ours = dependencies.protocolVersions
            let advice = UpdateAdvice.advise(companion: ours.min...ours.max,
                                             agentMin: refusal.details?["agentMin"].flatMap(Int.init),
                                             agentMax: refusal.details?["agentMax"].flatMap(Int.init))
            macVersion = refusal.details?["agentVersion"]
            Log.controller.error("Protocol versions don't overlap (this app \(String(describing: ours), privacy: .public), Mac \(self.macVersion ?? "?", privacy: .public)): \(String(describing: advice), privacy: .public)")
            screen = .mac(.updateNeeded(advice))
            return
        }
        screen = .mac(Self.macScreen(for: state))
    }

    private func refreshScreen() async {
        guard let session else { return }
        screen = .mac(Self.macScreen(for: await session.state))
    }

    static func macScreen(for state: ConnectionState) -> MacScreen {
        switch state {
        case .idle, .discovering, .claiming, .awaitingApproval, .connecting, .authenticating, .negotiating: .connecting
        case let .connected(kind): .connected(kind)
        case .reconnecting: .reconnecting
        case .suspended: .backgrounded
        case let .macUnavailable(reason): .unavailable(reason)
        case .failed(.unreachable): .unreachable
        case .failed(.versionUnsupported): .updateNeeded(.unknown)
        case .identityChanged: .identityChanged
        case .unpaired: .removed
        }
    }

    /// I7/I8 "Remove this Mac", Settings "Forget this Mac".
    public func forgetMac() async {
        Log.controller.notice("Forgetting the paired Mac \(self.mac?.agentID.uuidString ?? "none", privacy: .public)")
        if let session { await session.forget() }
        if let mac { try? dependencies.macs.delete(agentID: mac.agentID) }   // the store logs a failure
        stateTask?.cancel()
        session = nil
        mac = nil
        welcome = nil
        widgets.reset()
        dashboards.reset()
        automations.reset()
        usbPairing.set(nil)
        await usb.stop()
        screen = .welcome
    }

    /// I7/I8 "Pair again": back to the start, keeping nothing of the old pairing.
    public func pairAgain() async {
        await forgetMac()
    }

    /// A request on the live session (dashboards, widgets).
    public func request<B: BridgeBody, R: BridgeBody>(_ op: OperationID, _ body: B, as type: R.Type) async throws(CompanionSession.RequestError) -> R {
        guard let session else { throw .notConnected }
        return try await session.request(op, body, as: type)
    }

    // MARK: - Discovery

    private func startBrowsing() {
        Log.discovery.info("Bonjour browsing started")
        let browser = MacBrowser()
        self.browser = browser
        browserTask = Task { [weak self] in
            for await update in browser.updates { await self?.discoveryChanged(update) }
        }
        browser.start()
    }

    private func restartBrowsing() {
        Log.discovery.info("Restarting Bonjour browsing (Local Network was denied)")
        browser?.stop()
        browserTask?.cancel()
        localNetworkDenied = false
        startBrowsing()
    }

    private func discoveryChanged(_ state: DiscoveryState) async {
        switch state {
        case let .browsing(macs):
            if localNetworkDenied || macs.count != nearby.count {
                Log.discovery.info("Bonjour: \(macs.count, privacy: .public) Mac(s) nearby")
            }
            localNetworkDenied = false
            nearby = macs
            if let mac, let session {
                await session.discovered(macs.first { $0.advert.agentID == mac.agentID }?.endpoint)
            }
        case .localNetworkDenied:
            Log.discovery.error("Bonjour: Local Network access denied")
            localNetworkDenied = true
        case let .failed(detail):
            Log.controller.error("discovery failed: \(detail, privacy: .public)")
        }
    }

    // MARK: - Helpers

    private func loadIdentity() async throws -> DeviceIdentity {
        if let identity { return identity }
        let loaded: DeviceIdentity
        do {
            loaded = try await dependencies.identity()
        } catch {
            Log.controller.error("Device identity unavailable: \(String(describing: error), privacy: .public)")
            throw error
        }
        Log.controller.info("Device identity ready (\(loaded.storage.rawValue, privacy: .public))")
        identity = loaded
        keyStorage = loaded.storage
        return loaded
    }

    private func hello() -> Hello {
        Hello(protocolVersions: dependencies.protocolVersions, rendererLevel: CompanionRendererModule.rendererLevel,
              primitives: UINode.supportedTypes.sorted(), locale: Locale.current.identifier, appVersion: dependencies.appVersion)
    }
}

extension CompanionController.Dependencies {
    /// Tests and previews: an offline cache in a temporary folder.
    public func withTemporaryCache() -> Self {
        var copy = self
        copy.cache = CompanionCache(folder: FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)"))
        return copy
    }
}

/// The current pairing, readable from the USB link's queue.
final class PairingBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: USBLink.Pairing?
    func set(_ new: USBLink.Pairing?) { lock.withLock { value = new } }
    func get() -> USBLink.Pairing? { lock.withLock { value } }
}
