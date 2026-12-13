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
        onComparisonCode: @escaping @Sendable (String) -> Void
    ) async throws(PairingError) -> PairedMac {
        let queue = DispatchQueue(label: "macbridge.pairing")
        var sawWrongKey = false
        for host in payload.hosts {
            let observer = PinObserver()
            let parameters = BridgeTLS.clientParameters(identity: identity, agentPin: payload.agentPin, queue: queue) {
                if let pin = $0 { observer.set(pin) }
            }
            let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: payload.port)!,
                                          using: parameters)
            guard await Connector.open(connection, queue: queue, timeout: connectTimeout) == .ready else {
                if let seen = observer.get(SPKIPin.self), seen != payload.agentPin { sawWrongKey = true }
                continue
            }
            let rpc = FramedRPC(framed: NWFramedConnection(connection: connection, queue: queue))
            await rpc.start()
            defer { Task { await rpc.close() } }
            return try await claim(over: rpc, payload: payload, device: device, onComparisonCode: onComparisonCode)
        }
        throw sawWrongKey ? .wrongMac : .unreachable
    }

    private static func claim(
        over rpc: FramedRPC, payload: PairingPayload, device: DeviceInfo,
        onComparisonCode: @Sendable (String) -> Void
    ) async throws(PairingError) -> PairedMac {
        let claim = PairClaim(code: payload.code.text, deviceName: device.name, platform: device.platform, model: device.model)
        let pending: PairPending = try await call(rpc, .pairClaim, claim, timeout: 15)
        onComparisonCode(pending.comparisonCode)
        let wait = TimeInterval(pending.approvalTimeoutSeconds + 10)
        let result: PairResult = try await call(rpc, .pairResult, Empty(), deadlineMs: Int(wait * 1000), timeout: wait)
        guard result.agentID == payload.agentID else {
            throw .protocolFailure("the Mac answered with a different agent ID")
        }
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
            throw .timedOut
        } catch {
            throw .unreachable
        }
        if let error = message.header.error { throw .refused(error.code) }
        guard let result = message.body(as: R.self) else { throw .protocolFailure("unexpected \(op) response") }
        return result
    }
}
