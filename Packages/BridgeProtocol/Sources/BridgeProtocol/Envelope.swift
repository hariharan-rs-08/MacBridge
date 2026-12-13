import Foundation

/// Every message body: Codable, Sendable and comparable (for tests and fixtures).
public protocol BridgeBody: Codable, Sendable, Equatable {}

/// A body with no fields, encoded as `{}`.
public struct Empty: BridgeBody {
    public init() {}
}

public enum MessageKind: String, Codable, Sendable {
    case request, response, event, cancel, heartbeat, goodbye
}

/// The flat header every frame carries (docs 4.2). Decoded first; the body's
/// type is then chosen from `op` and `kind` (two-step decode).
public struct EnvelopeHeader: Sendable, Equatable {
    public var v: Int
    public var id: UUID
    public var kind: MessageKind
    public var op: OperationID?
    public var re: UUID?
    public var stream: UUID?
    public var seq: UInt64?
    public var idem: UUID?
    public var deadlineMs: Int?
    public var sentAt: Date
    public var error: WireError?
    /// Whether the frame has a non-null `body`.
    public var hasBody: Bool
}

extension EnvelopeHeader: Decodable {
    enum CodingKeys: String, CodingKey {
        case v, id, kind, op, re, stream, seq, idem, deadlineMs, sentAt, error, body
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decode(Int.self, forKey: .v)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(MessageKind.self, forKey: .kind)
        op = try c.decodeIfPresent(OperationID.self, forKey: .op)
        re = try c.decodeIfPresent(UUID.self, forKey: .re)
        stream = try c.decodeIfPresent(UUID.self, forKey: .stream)
        seq = try c.decodeIfPresent(UInt64.self, forKey: .seq)
        idem = try c.decodeIfPresent(UUID.self, forKey: .idem)
        deadlineMs = try c.decodeIfPresent(Int.self, forKey: .deadlineMs)
        sentAt = try c.decode(Date.self, forKey: .sentAt)
        error = try c.decodeIfPresent(WireError.self, forKey: .error)
        hasBody = c.contains(.body) ? !(try c.decodeNil(forKey: .body)) : false
    }
}

/// One frame: the header fields plus a typed body (or an error, in a response).
public struct Envelope<Body: BridgeBody>: Codable, Sendable, Equatable {
    public var v: Int
    public var id: UUID
    public var kind: MessageKind
    public var op: OperationID?
    public var re: UUID?
    public var stream: UUID?
    public var seq: UInt64?
    public var idem: UUID?
    public var deadlineMs: Int?
    public var sentAt: Date
    public var body: Body?
    public var error: WireError?

    public init(
        v: Int = ProtocolVersion.current, id: UUID = UUID(), kind: MessageKind, op: OperationID? = nil,
        re: UUID? = nil, stream: UUID? = nil, seq: UInt64? = nil, idem: UUID? = nil, deadlineMs: Int? = nil,
        sentAt: Date = Date(), body: Body? = nil, error: WireError? = nil
    ) {
        self.v = v; self.id = id; self.kind = kind; self.op = op; self.re = re; self.stream = stream
        self.seq = seq; self.idem = idem; self.deadlineMs = deadlineMs; self.sentAt = sentAt
        self.body = body; self.error = error
    }
}

extension Envelope {
    public static func request(_ op: OperationID, _ body: Body, idem: UUID? = nil, deadlineMs: Int? = nil) -> Envelope {
        Envelope(kind: .request, op: op, idem: idem, deadlineMs: deadlineMs, body: body)
    }

    public static func response(to request: EnvelopeHeader, _ body: Body) -> Envelope {
        Envelope(kind: .response, op: request.op, re: request.id, body: body)
    }

    public static func event(_ op: OperationID, stream: UUID, seq: UInt64, _ body: Body) -> Envelope {
        Envelope(kind: .event, op: op, stream: stream, seq: seq, body: body)
    }
}

extension Envelope where Body == Empty {
    public static func errorResponse(to request: EnvelopeHeader, _ error: WireError) -> Envelope {
        Envelope(kind: .response, op: request.op, re: request.id, error: error)
    }

    public static func cancel(_ requestID: UUID) -> Envelope {
        Envelope(kind: .cancel, re: requestID)
    }
}

extension Envelope where Body == Heartbeat {
    public static func heartbeat(agentTime: Date? = nil) -> Envelope {
        Envelope(kind: .heartbeat, body: Heartbeat(agentTime: agentTime))
    }
}

extension Envelope where Body == Goodbye {
    public static func goodbye(_ reason: GoodbyeReason, message: String? = nil) -> Envelope {
        Envelope(kind: .goodbye, body: Goodbye(reason: reason, message: message))
    }
}

/// A request body for an operation that needs the companion's native
/// confirmation sheet (docs 4.7 step 8, 6.7). Only that sheet sets `confirmed`.
public protocol ConfirmableBody: BridgeBody {
    var confirmed: Bool? { get }
}
