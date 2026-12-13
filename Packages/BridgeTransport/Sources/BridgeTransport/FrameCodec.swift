import Foundation

/// The largest payload a peer may send (ADR-014, docs 4.2).
public struct FrameLimit: Sendable, Equatable {
    public var maxPayload: Int

    public init(maxPayload: Int) { self.maxPayload = maxPayload }

    /// Before the device is authenticated: only pair.claim / pair.result / session.hello fit.
    public static let preAuth = FrameLimit(maxPayload: 4 * 1024)
    /// After `session.hello` succeeds.
    public static let postAuth = FrameLimit(maxPayload: 1024 * 1024)
}

public enum FrameError: Error, Equatable, Sendable {
    case tooLarge(length: Int, limit: Int)
    case empty
}

/// 4-byte big-endian payload length, then the payload (one JSON envelope).
public enum FrameCodec {
    public static let headerSize = 4

    public static func encode(_ payload: Data, limit: FrameLimit = .postAuth) throws(FrameError) -> Data {
        guard !payload.isEmpty else { throw .empty }
        guard payload.count <= limit.maxPayload else { throw .tooLarge(length: payload.count, limit: limit.maxPayload) }
        var frame = Data(capacity: headerSize + payload.count)
        let length = UInt32(payload.count)
        frame.append(UInt8(length >> 24))
        frame.append(UInt8(length >> 16 & 0xFF))
        frame.append(UInt8(length >> 8 & 0xFF))
        frame.append(UInt8(length & 0xFF))
        frame.append(payload)
        return frame
    }
}

/// Turns bytes arriving in any chunk sizes into whole frames.
///
/// An oversized length is rejected as soon as the 4-byte header has arrived,
/// before any payload is buffered, so a peer can't make us hold more than
/// `limit.maxPayload + 4` bytes. After an error the decoder is unusable: the
/// stream is out of sync and the connection must close.
public struct FrameDecoder: Sendable {
    public private(set) var limit: FrameLimit
    private var buffer = Data()
    private var failed: FrameError?

    public init(limit: FrameLimit = .preAuth) {
        self.limit = limit
    }

    /// Bytes held for an incomplete frame.
    public var bufferedByteCount: Int { buffer.count }

    /// Raise (or lower) the limit for frames whose header hasn't arrived yet,
    /// for example `.postAuth` once the session is authenticated.
    public mutating func setLimit(_ newLimit: FrameLimit) {
        limit = newLimit
    }

    public mutating func append(_ bytes: Data) throws(FrameError) -> [Data] {
        if let failed { throw failed }
        buffer.append(bytes)
        var frames: [Data] = []
        var offset = buffer.startIndex
        while buffer.endIndex - offset >= FrameCodec.headerSize {
            let length = Int(buffer[offset]) << 24 | Int(buffer[offset + 1]) << 16
                | Int(buffer[offset + 2]) << 8 | Int(buffer[offset + 3])
            if length == 0 { return try fail(.empty) }
            if length > limit.maxPayload { return try fail(.tooLarge(length: length, limit: limit.maxPayload)) }
            let start = offset + FrameCodec.headerSize
            guard buffer.endIndex - start >= length else { break }
            frames.append(buffer.subdata(in: start..<start + length))
            offset = start + length
        }
        // Drop consumed bytes once per call (not per frame) to keep appends cheap.
        if offset > buffer.startIndex {
            buffer = buffer.subdata(in: offset..<buffer.endIndex)
        }
        return frames
    }

    private mutating func fail(_ error: FrameError) throws(FrameError) -> [Data] {
        failed = error
        buffer = Data()
        throw error
    }
}
