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
        case rateLimited
        case other(String)

        public var message: String {
            switch self {
            case .notAPairingCode: "That isn't a MacBridge pairing code."
            case .expired: "This code has expired. Ask the Mac for a new one."
            case .rejected: "The Mac didn't allow this device."
            case .wrongMac: "Couldn't verify this Mac. Make sure you scanned the code on your own Mac's screen."
            case .addressNotAllowed: "This code points outside your local network and can't be used."
            case let .unreachable(name): "Couldn't reach \(name). Make sure this device is on the same network as the Mac."
            case .rateLimited: "Too many attempts. Wait a minute, then scan a new code."
            case let .other(text): text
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
    private var browserTask: Task<Void, Never>?
    private let log = Logger(subsystem: "com.macbridge.companion", category: "controller")

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
        dashboards = DashboardsModel(cache: dependencies.cache)
        widgets.cache = dependencies.cache
        let box = usbPairing
        usb = USBLink { box.get() }
    }

    // MARK: - Life cycle

    /// Loads the paired Mac (if any) and connects.
    public func launch() async {
        if dependencies.discovery { startBrowsing() }
        guard let saved = try? dependencies.macs.all().first else {
            screen = .welcome
            return
        }
        await connect(to: saved)
    }

    public func enterBackground() async {
        await session?.enterBackground()
        await usb.stop()
    }

    public func enterForeground() async {
        if dependencies.usb { _ = await usb.start() }
        await session?.enterForeground()
        if localNetworkDenied { restartBrowsing() }
    }

    public func networkChanged() async { await session?.networkChanged() }

    public func retry() async { await session?.retry() }

    // MARK: - Pairing (I1, I3, I4)

    /// The scanner read a code, or the user pasted a link.
    public func handleScanned(_ text: String) {
        let payload: PairingPayload
        do {
            payload = try PairingPayload.parse(text.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            screen = .pairingProblem(error == .tooManyHosts || Self.isAddressRefusal(error) ? .addressNotAllowed : .notAPairingCode)
            return
        }
        pairingTask?.cancel()
        screen = .pairing(.connecting(macName: payload.macName))
        pairingTask = Task { await pair(payload) }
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
        do {
            let identity = try await loadIdentity()
            let mac = try await PairingClient.pair(payload: payload, identity: identity.identity, device: dependencies.device) { code in
                Task { @MainActor [weak self] in
                    guard let self, case .pairing = self.screen else { return }
                    self.screen = .pairing(.awaitingApproval(macName: payload.macName, code: code,
                                                             deadline: Date().addingTimeInterval(120)))
                }
            }
            guard !Task.isCancelled else { return }
            // One Mac at a time in Phase 1: pairing again replaces the old one.
            if let old = self.mac, old.agentID != mac.agentID { try? dependencies.macs.delete(agentID: old.agentID) }
            try dependencies.macs.save(mac)
            await connect(to: mac)
        } catch let error as PairingError {
            guard !Task.isCancelled else { return }
            screen = .pairingProblem(Self.problem(for: error, macName: payload.macName))
        } catch {
            guard !Task.isCancelled else { return }
            screen = .pairingProblem(.other("Pairing failed: \(error.localizedDescription)"))
        }
    }

    public func cancelPairing() {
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
            default: .other("The Mac refused: \(code.rawValue)")
            }
        case let .protocolFailure(detail): .other("Something went wrong while pairing (\(detail)).")
        }
    }

    // MARK: - The paired Mac (I5–I8)

    private func connect(to mac: PairedMac) async {
        await session?.disconnect()
        widgets.reset()
        widgets.showCached(for: mac.agentID)
        dashboards.showCached(for: mac.agentID)
        stateTask?.cancel()
        self.mac = mac
        do {
            let identity = try await loadIdentity()
            usbPairing.set(USBLink.Pairing(agentID: mac.agentID, deviceID: mac.deviceID, key: mac.usbLinkKey))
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
            screen = .pairingProblem(.other("This device's key isn't available: \(error.localizedDescription)"))
        }
    }

    private func sessionChanged(_ state: ConnectionState) async {
        history.append("\(Date().formatted(.iso8601)) \(state)")
        log.info("connection: \(String(describing: state), privacy: .public)")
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
            try? dependencies.macs.delete(agentID: mac.agentID)
        }
        if case .pairing = screen { return }
        if case .pairingProblem = screen { return }
        if state == .failed(.versionUnsupported), let refusal = await session?.versionRefusal {
            let ours = dependencies.protocolVersions
            let advice = UpdateAdvice.advise(companion: ours.min...ours.max,
                                             agentMin: refusal.details?["agentMin"].flatMap(Int.init),
                                             agentMax: refusal.details?["agentMax"].flatMap(Int.init))
            macVersion = refusal.details?["agentVersion"]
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
        if let session { await session.forget() }
        if let mac { try? dependencies.macs.delete(agentID: mac.agentID) }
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
        let browser = MacBrowser()
        self.browser = browser
        browserTask = Task { [weak self] in
            for await update in browser.updates { await self?.discoveryChanged(update) }
        }
        browser.start()
    }

    private func restartBrowsing() {
        browser?.stop()
        browserTask?.cancel()
        localNetworkDenied = false
        startBrowsing()
    }

    private func discoveryChanged(_ state: DiscoveryState) async {
        switch state {
        case let .browsing(macs):
            localNetworkDenied = false
            nearby = macs
            if let mac, let session {
                await session.discovered(macs.first { $0.advert.agentID == mac.agentID }?.endpoint)
            }
        case .localNetworkDenied:
            localNetworkDenied = true
        case let .failed(detail):
            log.error("discovery failed: \(detail, privacy: .public)")
        }
    }

    // MARK: - Helpers

    private func loadIdentity() async throws -> DeviceIdentity {
        if let identity { return identity }
        let loaded = try await dependencies.identity()
        identity = loaded
        keyStorage = loaded.storage
        return loaded
    }

    private func hello() -> Hello {
        Hello(protocolVersions: dependencies.protocolVersions, rendererLevel: CompanionRendererModule.rendererLevel,
              primitives: UINode.level1Types.sorted(), locale: Locale.current.identifier, appVersion: dependencies.appVersion)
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
