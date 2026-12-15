import Foundation
import Network

/// Network.framework framer for MacBridge frames (ADR-014): a 4-byte
/// big-endian length, then one JSON envelope. Used on both transports
/// (Wi-Fi and the USB pipe), on top of TLS.
///
/// Each connection starts with the pre-authentication limit (4 KiB). The
/// session layer raises it to 1 MiB with `BridgeFramer.raiseLimitContext`
/// once `session.hello` has succeeded, so an unauthenticated peer can never
/// make us buffer a large frame.
public final class BridgeFramer: NWProtocolFramerImplementation {
    public static let label = "MacBridge"
    public static let definition = NWProtocolFramer.Definition(implementation: BridgeFramer.self)

    /// Framer-level failure, surfaced as the connection's error.
    public static let frameTooLarge = NWError.posix(.EMSGSIZE)
    public static let emptyFrame = NWError.posix(.EBADMSG)

    private static let raiseLimitKey = "macbridge.raiseLimit"

    private var limit = FrameLimit.preAuth

    public required init(framer: NWProtocolFramer.Instance) {}

    public func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult { .ready }

    public func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        while true {
            var length: Int?
            let parsed = framer.parseInput(minimumIncompleteLength: FrameCodec.headerSize,
                                           maximumLength: FrameCodec.headerSize) { buffer, _ in
                guard let buffer, buffer.count >= FrameCodec.headerSize else { return 0 }
                length = Int(buffer[0]) << 24 | Int(buffer[1]) << 16 | Int(buffer[2]) << 8 | Int(buffer[3])
                return FrameCodec.headerSize
            }
            guard parsed, let length else { return FrameCodec.headerSize }
            guard length > 0 else {
                Log.transport.error("Inbound empty frame; failing the connection")
                framer.markFailed(error: Self.emptyFrame)
                return 0
            }
            guard length <= limit.maxPayload else {
                Log.transport.error("Inbound frame of \(length, privacy: .public) bytes exceeds the \(self.limit.maxPayload, privacy: .public)-byte limit; failing the connection")
                framer.markFailed(error: Self.frameTooLarge)
                return 0
            }
            let message = NWProtocolFramer.Message(definition: Self.definition)
            if !framer.deliverInputNoCopy(length: length, message: message, isComplete: true) {
                return 0
            }
        }
    }

    public func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message,
                             messageLength: Int, isComplete: Bool) {
        if message[Self.raiseLimitKey] as? Bool == true {
            limit = .postAuth
            Log.transport.debug("Inbound frame limit raised to \(FrameLimit.postAuth.maxPayload, privacy: .public) bytes")
            return
        }
        guard messageLength > 0 else {
            Log.transport.error("Outbound empty frame; failing the connection")
            framer.markFailed(error: Self.emptyFrame)
            return
        }
        guard messageLength <= FrameLimit.postAuth.maxPayload else {
            Log.transport.error("Outbound frame of \(messageLength, privacy: .public) bytes exceeds the limit; failing the connection")
            framer.markFailed(error: Self.frameTooLarge)
            return
        }
        let length = UInt32(messageLength)
        framer.writeOutput(data: Data([UInt8(length >> 24), UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF)]))
        do {
            try framer.writeOutputNoCopy(length: messageLength)
        } catch {
            Log.transport.error("Writing a frame failed: \(String(describing: error), privacy: .public)")
            framer.markFailed(error: error as? NWError ?? .posix(.EIO))
        }
    }

    public func wakeup(framer: NWProtocolFramer.Instance) {}
    public func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    public func cleanup(framer: NWProtocolFramer.Instance) {}

    // MARK: - Using it

    /// Adds the framer on top of an existing protocol stack (TCP, or TLS over TCP).
    public static func add(to parameters: NWParameters) {
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolFramer.Options(definition: definition), at: 0)
    }

    /// Context for sending one frame.
    public static var frameContext: NWConnection.ContentContext {
        NWConnection.ContentContext(identifier: "macbridge.frame", metadata: [NWProtocolFramer.Message(definition: definition)])
    }

    /// Context for the control message that raises the inbound limit to 1 MiB.
    /// Nothing is written to the wire.
    public static var raiseLimitContext: NWConnection.ContentContext {
        let message = NWProtocolFramer.Message(definition: definition)
        message[raiseLimitKey] = true
        return NWConnection.ContentContext(identifier: "macbridge.raiseLimit", metadata: [message])
    }
}
