import Foundation

extension OperationID {
    public static let sessionHello: OperationID = "session.hello"
    public static let pairClaim: OperationID = "pair.claim"
    public static let pairResult: OperationID = "pair.result"
    public static let capabilitiesList: OperationID = "capabilities.list"
    public static let deviceForget: OperationID = "device.forget"
}

/// How one operation is spoken on the wire.
public struct OperationSpec: Sendable {
    public let op: OperationID
    public let request: any BridgeBody.Type
    public let response: any BridgeBody.Type
    public let event: (any BridgeBody.Type)?      // subscriptions only
    public let idempotent: Bool                   // safe to resend after reconnect (docs 4.7)
    public let preAuth: Bool                      // allowed before the device is known (docs 4.7 step 3)

    public init(_ op: OperationID, request: any BridgeBody.Type, response: any BridgeBody.Type,
                event: (any BridgeBody.Type)? = nil, idempotent: Bool, preAuth: Bool = false) {
        self.op = op
        self.request = request
        self.response = response
        self.event = event
        self.idempotent = idempotent
        self.preAuth = preAuth
    }
}

/// A decoded frame: the header and its typed body (if any).
public struct IncomingMessage: Sendable {
    public let header: EnvelopeHeader
    public let body: (any BridgeBody)?

    public func body<T: BridgeBody>(as type: T.Type) -> T? { body as? T }
}

/// Why a frame was refused. `code` is what goes back on the wire.
public enum ProtocolError: Error, Equatable, Sendable {
    case malformed(String)                                    // not a valid envelope at all
    case violation(String)                                    // valid JSON, breaks a rule
    case unknownOperation(OperationID, requestID: UUID)       // answer with an error response
    case invalidBody(OperationID?, requestID: UUID?, String)  // answer with an error response

    public var code: ErrorCode {
        switch self {
        case .malformed, .violation: .protocolViolation
        case .unknownOperation: .unknownOperation
        case .invalidBody: .invalidBody
        }
    }

    /// Requests that failed this way get an error response; anything else closes the session.
    public var answerable: Bool {
        switch self {
        case .unknownOperation: true
        case let .invalidBody(_, requestID, _): requestID != nil
        case .malformed, .violation: false
        }
    }
}

/// The two-step decode of docs 4.2: read the header, check the envelope rules,
/// then decode the body with the type registered for `op` and `kind`.
public struct OperationRegistry: Sendable {
    private let specs: [OperationID: OperationSpec]

    public init(_ specs: [OperationSpec]) {
        self.specs = Dictionary(uniqueKeysWithValues: specs.map { ($0.op, $0) })
    }

    public subscript(op: OperationID) -> OperationSpec? { specs[op] }
    public var operations: [OperationID] { specs.keys.sorted { $0.rawValue < $1.rawValue } }

    /// Protocol version 1: the operations of the Phase 1 secure slice.
    public static let v1 = OperationRegistry([
        OperationSpec(.sessionHello, request: Hello.self, response: Welcome.self, idempotent: true, preAuth: true),
        OperationSpec(.pairClaim, request: PairClaim.self, response: PairPending.self, idempotent: false, preAuth: true),
        OperationSpec(.pairResult, request: Empty.self, response: PairResult.self, idempotent: true, preAuth: true),
        OperationSpec(.capabilitiesList, request: Empty.self, response: CapabilityList.self, idempotent: true),
        OperationSpec(.deviceForget, request: Empty.self, response: Empty.self, idempotent: true),
        OperationSpec(.uiCatalog, request: UICatalogRequest.self, response: UICatalog.self, idempotent: true),
        OperationSpec(.metricsSnapshot, request: MetricsSubscription.self, response: MetricsSnapshot.self, idempotent: true),
        OperationSpec(.metricsSubscribe, request: MetricsSubscription.self, response: MetricsSnapshot.self,
                      event: MetricsSnapshot.self, idempotent: true),
        // Phase 3: controls (docs 4.3)
        OperationSpec(.stateSubscribe, request: StateSubscription.self, response: StateSnapshot.self,
                      event: StateSnapshot.self, idempotent: true),
        OperationSpec(.stateSnapshot, request: StateSubscription.self, response: StateSnapshot.self, idempotent: true),
        OperationSpec(.appsLaunch, request: LaunchApp.self, response: Empty.self, idempotent: false),
        OperationSpec(.processesQuit, request: QuitApp.self, response: Empty.self, idempotent: false),
        OperationSpec(.audioSetVolume, request: SetVolume.self, response: Empty.self, idempotent: true),
        OperationSpec(.audioSetMute, request: SetMute.self, response: Empty.self, idempotent: true),
        OperationSpec(.audioSetOutput, request: SetOutput.self, response: Empty.self, idempotent: true),
        OperationSpec(.audioSetDeviceVolume, request: SetDeviceVolume.self, response: Empty.self, idempotent: true),
        OperationSpec(.mediaKey, request: MediaKeyPress.self, response: Empty.self, idempotent: false),
        OperationSpec(.mediaAppCommand, request: MediaAppCommand.self, response: Empty.self, idempotent: false),
        OperationSpec(.mediaArtwork, request: ArtworkRequest.self, response: Artwork.self, idempotent: true),
        OperationSpec(.appsIcon, request: ArtworkRequest.self, response: Artwork.self, idempotent: true),
        OperationSpec(.serversStop, request: ServerRef.self, response: Empty.self, idempotent: false),
        OperationSpec(.serversRestart, request: ServerRef.self, response: Empty.self, idempotent: false),
        OperationSpec(.bluetoothConnect, request: BluetoothDeviceRef.self, response: Empty.self, idempotent: true),
        OperationSpec(.bluetoothDisconnect, request: BluetoothDeviceRef.self, response: Empty.self, idempotent: true),
        OperationSpec(.bluetoothDisconnectInput, request: BluetoothDeviceRef.self, response: Empty.self, idempotent: true),
        OperationSpec(.systemLock, request: Empty.self, response: Empty.self, idempotent: true),
        OperationSpec(.systemWake, request: Empty.self, response: Empty.self, idempotent: true),
        OperationSpec(.systemKeepAwake, request: KeepAwakeRequest.self, response: Empty.self, idempotent: true),
        OperationSpec(.shortcutsRun, request: RunShortcut.self, response: Empty.self, idempotent: false),
        OperationSpec(.grantsRequest, request: GrantRequest.self, response: Empty.self, idempotent: true),
        OperationSpec(.commandOutcome, request: CommandOutcomeQuery.self, response: CommandOutcome.self, idempotent: true),
        // Phase 4: dashboards (docs 4.10)
        OperationSpec(.dashboardsList, request: Empty.self, response: DashboardList.self, event: DashboardList.self, idempotent: true),
        OperationSpec(.dashboardsSave, request: Dashboard.self, response: DashboardSaved.self, idempotent: true),
        OperationSpec(.dashboardsDelete, request: DashboardDelete.self, response: Empty.self, idempotent: true),
        // Phase 5: developer dashboard (FR-08)
        OperationSpec(.simulatorBoot, request: SimulatorAction.self, response: Empty.self, idempotent: true),
        OperationSpec(.simulatorShutdown, request: SimulatorAction.self, response: Empty.self, idempotent: true),
        // Phase 6: automation and notifications (FR-10, FR-11)
        OperationSpec(.automationsList, request: Empty.self, response: AutomationList.self, event: AutomationList.self, idempotent: true),
        OperationSpec(.automationsSave, request: Automation.self, response: AutomationSaved.self, idempotent: true),
        OperationSpec(.automationsDelete, request: AutomationRef.self, response: Empty.self, idempotent: true),
        OperationSpec(.automationsSetEnabled, request: AutomationRef.self, response: Empty.self, idempotent: true),
        OperationSpec(.automationsRun, request: AutomationRef.self, response: AutomationRun.self, idempotent: false),
        OperationSpec(.automationsHistory, request: Empty.self, response: AutomationHistory.self, event: AutomationHistory.self, idempotent: true),
        OperationSpec(.notificationsHistory, request: Empty.self, response: NotificationHistory.self, event: NotificationHistory.self, idempotent: true),
        OperationSpec(.notificationsPreferences, request: NotificationPreferences.self, response: NotificationPreferences.self, idempotent: true),
        OperationSpec(.notificationsPost, request: PostAlert.self, response: Empty.self, idempotent: false),
        // New Automation: start from an example (design 2026-12)
        OperationSpec(.automationTemplates, request: Empty.self, response: AutomationTemplateList.self, idempotent: true),
        OperationSpec(.automationCreateFromTemplate, request: CreateFromTemplate.self, response: AutomationCreated.self, idempotent: false),
    ])

    /// Deepest JSON nesting accepted in a frame, checked on the raw bytes
    /// before decoding (a hostile document can't exhaust the decoder's stack).
    public static let maxFrameNesting = 32

    public func decode(_ frame: Data) throws(ProtocolError) -> IncomingMessage {
        guard CatalogLoader.rawNesting(frame) <= Self.maxFrameNesting else {
            throw .malformed("nested deeper than \(Self.maxFrameNesting) levels")
        }
        let decoder = BridgeJSON.decoder()
        let header: EnvelopeHeader
        do {
            header = try decoder.decode(EnvelopeHeader.self, from: frame)
        } catch {
            throw .malformed("not a MacBridge envelope: \(Self.describe(error))")
        }
        guard ProtocolVersion.supported.contains(header.v) else {
            throw .violation("envelope version \(header.v) not supported")
        }

        switch header.kind {
        case .request:
            guard let op = header.op else { throw .violation("request without op") }
            guard header.re == nil else { throw .violation("request with re") }
            guard let spec = specs[op] else { throw .unknownOperation(op, requestID: header.id) }
            guard header.hasBody else { throw .invalidBody(op, requestID: header.id, "missing body") }
            return IncomingMessage(header: header, body: try Self.body(spec.request, frame, header))

        case .response:
            guard header.re != nil, let op = header.op else { throw .violation("response without re or op") }
            guard header.hasBody != (header.error != nil) else {
                throw .violation("response must have exactly one of body and error")
            }
            // A newer agent may answer operations this build doesn't know
            // (an action from an agent-defined widget, ADR-020): keep the
            // header, skip the body.
            guard let spec = specs[op] else { return IncomingMessage(header: header, body: nil) }
            if header.error != nil { return IncomingMessage(header: header, body: nil) }
            return IncomingMessage(header: header, body: try Self.body(spec.response, frame, header))

        case .event:
            guard header.stream != nil, header.seq != nil, let op = header.op else {
                throw .violation("event without stream, seq or op")
            }
            guard let spec = specs[op] else { return IncomingMessage(header: header, body: nil) }
            guard let eventType = spec.event else { throw .violation("\(op) has no events") }
            guard header.hasBody else { throw .violation("event without body") }
            return IncomingMessage(header: header, body: try Self.body(eventType, frame, header))

        case .cancel:
            guard header.re != nil, !header.hasBody else { throw .violation("cancel needs re and no body") }
            return IncomingMessage(header: header, body: nil)

        case .heartbeat:
            return IncomingMessage(header: header, body: header.hasBody ? try Self.body(Heartbeat.self, frame, header) : Heartbeat())

        case .goodbye:
            guard header.hasBody else { throw .violation("goodbye without body") }
            return IncomingMessage(header: header, body: try Self.body(Goodbye.self, frame, header))
        }
    }

    private struct BodyOnly<T: BridgeBody>: Decodable { let body: T }

    private static func body<T: BridgeBody>(_ type: T.Type, _ frame: Data, _ header: EnvelopeHeader) throws(ProtocolError) -> any BridgeBody {
        do {
            return try BridgeJSON.decoder().decode(BodyOnly<T>.self, from: frame).body
        } catch {
            throw .invalidBody(header.op, requestID: header.kind == .request ? header.id : nil, describe(error))
        }
    }

    static func describe(_ error: Error) -> String {
        guard let error = error as? DecodingError else { return String(describing: error) }
        func path(_ context: DecodingError.Context) -> String {
            context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
        }
        switch error {
        case let .keyNotFound(key, context): return "missing \"\(key.stringValue)\" at \(path(context).isEmpty ? "top level" : path(context))"
        case let .typeMismatch(_, context), let .valueNotFound(_, context), let .dataCorrupted(context):
            return "\(context.debugDescription) at \(path(context))"
        @unknown default: return String(describing: error)
        }
    }
}

extension BridgeJSON {
    /// Encodes any envelope for sending (the framer adds the length prefix).
    public static func encode<B: BridgeBody>(_ envelope: Envelope<B>) throws -> Data {
        try encoder().encode(envelope)
    }
}
