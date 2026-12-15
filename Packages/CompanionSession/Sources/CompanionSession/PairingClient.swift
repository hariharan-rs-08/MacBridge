import BridgeProtocol
import BridgeSecurity
import BridgeTransport
import Foundation
import Network
import Security

/// What the companion sends about itself when pairing (shown on the Mac, UX M4).
public struct DeviceInfo: Sendable, Equatable {
    public var name: String
    public var platform: String
    public var model: String

    public init(name: String, platform: String, model: String) {
        self.name = name
        self.platform = platform
        self.model = model
    }
}

/// A Mac this companion is paired with: what the Keychain and store keep.
public struct PairedMac: Codable, Sendable, Equatable {
    public var agentID: UUID
    public var agentName: String
    public var agentPin: SPKIPin
    public var hosts: [String]
    public var port: UInt16
    public var deviceID: UUID
    public var grants: [PermissionID]
    public var usbLinkKey: Data

    public init(agentID: UUID, agentName: String, agentPin: SPKIPin, hosts: [String], port: UInt16,
                deviceID: UUID, grants: [PermissionID], usbLinkKey: Data) {
        self.agentID = agentID
        self.agentName = agentName
        self.agentPin = agentPin
        self.hosts = hosts
        self.port = port
        self.deviceID = deviceID
        self.grants = grants
        self.usbLinkKey = usbLinkKey
    }
}

public enum PairingError: Error, Equatable, Sendable {
    case unreachable                 // none of the link's addresses answered
    case wrongMac                    // something answered with a different key (UX I4)
    case refused(ErrorCode)          // pair.code_invalid, pair.code_expired, pair.rejected
    case timedOut
    case protocolFailure(String)
}

/// The companion's side of pairing (ADR-013 steps 2–9): connect with the
/// agent's key pinned from the QR code and the device identity presented,
/// send `pair.claim`, show the comparison code, wait on `pair.result`.
public enum PairingClient {
    public static func pair(
        payload: PairingPayload,
        identity: SecIdentity,
        device: DeviceInfo,
        connectTimeout: TimeInterval = 10,
        onWaiting: @escaping @Sendable (NWError) -> Void = { _ in },
        onComparisonCode: @escaping @Sendable (String) -> Void
    ) async throws(PairingError) -> PairedMac {
        let queue = DispatchQueue(label: "macbridge.pairing")
        var sawWrongKey = false
        let hostList = payload.hosts.joined(separator: ", ")
        Log.pairing.notice("Pairing: trying \(payload.hosts.count, privacy: .public) address(es) [\(hostList, privacy: .public)] on port \(payload.port, privacy: .public), agent \(payload.agentID, privacy: .public), \(connectTimeout, privacy: .public) s each")
        for (index, host) in payload.hosts.enumerated() {
            Log.pairing.info("Pairing: trying \(host, privacy: .public):\(payload.port, privacy: .public) (\(index + 1, privacy: .public) of \(payload.hosts.count, privacy: .public))")
            let observer = PinObserver()
            let parameters = BridgeTLS.clientParameters(identity: identity, agentPin: payload.agentPin, queue: queue,
                                                        connectionTimeout: Int(connectTimeout)) {
                if let pin = $0 { observer.set(pin) }
                let verdict = $0 == nil ? "no usable key" : $0 == payload.agentPin ? "the pinned key" : "a DIFFERENT key (pin mismatch)"
                Log.pairing.info("Pairing: TLS: \(host, privacy: .public) presented \(verdict, privacy: .public)")
            }
            let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: payload.port)!,
                                          using: parameters)
            guard await Connector.open(connection, queue: queue, timeout: connectTimeout, onWaiting: onWaiting) == .ready else {
                if let seen = observer.get(SPKIPin.self), seen != payload.agentPin { sawWrongKey = true }
                Log.pairing.error("Pairing: no connection to \(host, privacy: .public):\(payload.port, privacy: .public) (wrong key seen so far: \(sawWrongKey, privacy: .public)); trying the next address")
                continue
            }
            Log.pairing.notice("Pairing: connected to \(host, privacy: .public):\(payload.port, privacy: .public); sending pair.claim")
            let rpc = FramedRPC(framed: NWFramedConnection(connection: connection, queue: queue))
            await rpc.start()
            defer { Task { await rpc.close() } }
            return try await claim(over: rpc, payload: payload, device: device, onComparisonCode: onComparisonCode)
        }
        Log.pairing.error("Pairing failed: none of \(payload.hosts.count, privacy: .public) address(es) [\(hostList, privacy: .public)] connected; \(sawWrongKey ? "one presented a different key (wrongMac)" : "unreachable", privacy: .public)")
        throw sawWrongKey ? .wrongMac : .unreachable
    }

    /// Pairing over the USB cable (docs 7.4): the link came from the Mac over
    /// the pipe instead of a QR code; the TLS claim runs through the splice.
    /// The agent's key is pinned and the comparison code shown, as over Wi-Fi.
    public static func pair(
        payload: PairingPayload,
        over splice: USBLink.Splice,
        identity: SecIdentity,
        device: DeviceInfo,
        connectTimeout: TimeInterval = 10,
        onComparisonCode: @escaping @Sendable (String) -> Void
    ) async throws(PairingError) -> PairedMac {
        let queue = DispatchQueue(label: "macbridge.pairing.usb")
        Log.pairing.notice("Pairing over USB with agent \(payload.agentID, privacy: .public) (splice port \(splice.port, privacy: .public))")
        let observer = PinObserver()
        let parameters = BridgeTLS.clientParameters(identity: identity, agentPin: payload.agentPin, queue: queue,
                                                    connectionTimeout: Int(connectTimeout)) {
            if let pin = $0 { observer.set(pin) }
            let verdict = $0 == nil ? "no usable key" : $0 == payload.agentPin ? "the pinned key" : "a DIFFERENT key (pin mismatch)"
            Log.pairing.info("Pairing over USB: TLS: the Mac presented \(verdict, privacy: .public)")
        }
        let (connection, outcome) = await splice.connect(using: parameters, queue: queue, timeout: connectTimeout)
        guard outcome == .ready else {
            connection.cancel()
            if let seen = observer.get(SPKIPin.self), seen != payload.agentPin {
                Log.pairing.error("Pairing over USB failed: the Mac's key doesn't match the offer")
                throw .wrongMac
            }
            Log.pairing.error("Pairing over USB failed: no TLS connection through the cable")
            throw .unreachable
        }
        Log.pairing.notice("Pairing over USB: connected; sending pair.claim")
        let rpc = FramedRPC(framed: NWFramedConnection(connection: connection, queue: queue))
        await rpc.start()
        defer { Task { await rpc.close() } }
        return try await claim(over: rpc, payload: payload, device: device, onComparisonCode: onComparisonCode)
    }

    private static func claim(
        over rpc: FramedRPC, payload: PairingPayload, device: DeviceInfo,
        onComparisonCode: @Sendable (String) -> Void
    ) async throws(PairingError) -> PairedMac {
        let claim = PairClaim(code: payload.code.text, deviceName: device.name, platform: device.platform, model: device.model)
        let pending: PairPending = try await call(rpc, .pairClaim, claim, timeout: 15)
        Log.pairing.notice("Pairing: claim accepted; waiting up to \(pending.approvalTimeoutSeconds, privacy: .public) s for approval on the Mac")
        onComparisonCode(pending.comparisonCode)
        let wait = TimeInterval(pending.approvalTimeoutSeconds + 10)
        let result: PairResult = try await call(rpc, .pairResult, Empty(), deadlineMs: Int(wait * 1000), timeout: wait)
        guard result.agentID == payload.agentID else {
            Log.pairing.error("Pairing: the Mac approved with agent \(result.agentID, privacy: .public), but the link names \(payload.agentID, privacy: .public)")
            throw .protocolFailure("the Mac answered with a different agent ID")
        }
        Log.pairing.notice("Pairing: approved by the Mac; device \(result.deviceID, privacy: .public), \(result.grants.count, privacy: .public) permission(s) granted")
        return PairedMac(agentID: result.agentID, agentName: payload.macName, agentPin: payload.agentPin,
                         hosts: payload.hosts, port: payload.port, deviceID: result.deviceID,
                         grants: result.grants, usbLinkKey: result.usbLinkKey)
    }

    private static func call<B: BridgeBody, R: BridgeBody>(
        _ rpc: FramedRPC, _ op: OperationID, _ body: B, deadlineMs: Int? = nil, timeout: TimeInterval
    ) async throws(PairingError) -> R {
        let message: IncomingMessage
        do {
            message = try await rpc.request(op, body, deadlineMs: deadlineMs, timeout: timeout)
        } catch is RequestTimedOut {
            Log.pairing.error("Pairing: \(op.rawValue, privacy: .public) got no answer within \(timeout, privacy: .public) s (shown as timed out)")
            throw .timedOut
        } catch {
            // A connection that is dropped right after TLS usually means the Mac
            // refused this device's certificate or source address (TLS 1.3
            // reports ready before the server has checked the client).
            Log.pairing.error("Pairing: \(op.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public) (shown as unreachable)")
            throw .unreachable
        }
        if let error = message.header.error {
            Log.pairing.error("Pairing: the Mac refused \(op.rawValue, privacy: .public): \(error.code.rawValue, privacy: .public)")
            throw .refused(error.code)
        }
        guard let result = message.body(as: R.self) else {
            Log.pairing.error("Pairing: unexpected \(op.rawValue, privacy: .public) response body")
            throw .protocolFailure("unexpected \(op) response")
        }
        return result
    }
}
