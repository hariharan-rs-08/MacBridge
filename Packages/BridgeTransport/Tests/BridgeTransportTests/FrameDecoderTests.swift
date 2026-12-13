import Foundation
import Testing
@testable import BridgeTransport

/// Deterministic random numbers for the chunking test (SplitMix64).
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func payload(_ count: Int, seed: UInt8 = 1) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &+ Int(seed)) })
}

private func frame(_ data: Data) throws -> Data { try FrameCodec.encode(data) }

@Suite("FrameCodec and FrameDecoder")
struct FrameDecoderTests {
    @Test func moduleIsLinked() {
        #expect(BridgeTransportModule.name == "BridgeTransport")
    }

    @Test func headerIsBigEndianLength() throws {
        let encoded = try FrameCodec.encode(Data([9, 8, 7, 6, 5]))
        #expect(Array(encoded) == [0, 0, 0, 5, 9, 8, 7, 6, 5])
        let large = try FrameCodec.encode(payload(70_000))
        #expect(Array(large.prefix(4)) == [0, 1, 0x11, 0x70])
    }

    @Test func encodeRejectsEmptyAndOversized() {
        #expect(throws: FrameError.empty) { try FrameCodec.encode(Data()) }
        #expect(throws: FrameError.tooLarge(length: 4097, limit: 4096)) { try FrameCodec.encode(payload(4097), limit: .preAuth) }
    }

    @Test func partialHeaderWaits() throws {
        var decoder = FrameDecoder()
        let bytes = try frame(payload(10))
        #expect(try decoder.append(bytes.prefix(2)).isEmpty)
        #expect(decoder.bufferedByteCount == 2)
        #expect(try decoder.append(bytes.dropFirst(2)) == [payload(10)])
        #expect(decoder.bufferedByteCount == 0)
    }

    @Test func splitPayload() throws {
        var decoder = FrameDecoder()
        let bytes = try frame(payload(1000))
        #expect(try decoder.append(bytes.prefix(600)).isEmpty)
        #expect(try decoder.append(bytes.dropFirst(600)) == [payload(1000)])
    }

    @Test func severalFramesInOneChunk() throws {
        var decoder = FrameDecoder()
        let a = payload(3, seed: 1), b = payload(4000, seed: 2), c = payload(1, seed: 3)
        let bytes = try frame(a) + frame(b) + frame(c) + frame(a).prefix(3)
        #expect(try decoder.append(bytes) == [a, b, c])
        #expect(decoder.bufferedByteCount == 3)   // the start of a fourth frame
    }

    @Test func byteByByte() throws {
        var decoder = FrameDecoder()
        let originals = [payload(5, seed: 7), payload(300, seed: 8), payload(1, seed: 9)]
        var received: [Data] = []
        for byte in try originals.map(frame).reduce(Data(), +) {
            received += try decoder.append(Data([byte]))
        }
        #expect(received == originals)
    }

    @Test func exactlyAtTheLimitIsAccepted() throws {
        var decoder = FrameDecoder(limit: .preAuth)
        #expect(try decoder.append(frame(payload(4096))) == [payload(4096)])
    }

    @Test func overTheLimitIsRejectedAsSoonAsTheHeaderArrives() throws {
        var decoder = FrameDecoder(limit: .preAuth)
        let header = try frame(payload(4097)).prefix(4)   // no payload sent yet
        #expect(throws: FrameError.tooLarge(length: 4097, limit: 4096)) { try decoder.append(header) }
        #expect(decoder.bufferedByteCount == 0)
    }

    @Test func zeroLengthIsRejected() {
        var decoder = FrameDecoder()
        #expect(throws: FrameError.empty) { try decoder.append(Data([0, 0, 0, 0])) }
    }

    @Test func staysFailedAfterAnError() throws {
        var decoder = FrameDecoder()
        _ = try? decoder.append(Data([0, 0, 0, 0]))
        #expect(throws: FrameError.empty) { try decoder.append(frame(payload(5))) }
    }

    @Test func raisingTheLimitAfterAuthentication() throws {
        var decoder = FrameDecoder(limit: .preAuth)
        #expect(try decoder.append(frame(payload(100))).count == 1)
        decoder.setLimit(.postAuth)
        #expect(try decoder.append(frame(payload(500_000))) == [payload(500_000)])
        #expect(throws: FrameError.tooLarge(length: 1_048_577, limit: 1_048_576)) {
            try decoder.append(Data([0, 0x10, 0, 1]))
        }
    }

    @Test func randomChunkingRoundTrips() throws {
        var random = SeededRandom(state: 2026)
        for _ in 0..<200 {
            let originals = (0..<Int.random(in: 1...8, using: &random)).map { i in
                payload(Int.random(in: 1...5000, using: &random), seed: UInt8(i))
            }
            let stream = try originals.map(frame).reduce(Data(), +)
            var decoder = FrameDecoder(limit: .postAuth)
            var received: [Data] = []
            var index = 0
            while index < stream.count {
                let size = Int.random(in: 1...4096, using: &random)
                let end = min(index + size, stream.count)
                received += try decoder.append(stream.subdata(in: index..<end))
                index = end
            }
            #expect(received == originals)
            #expect(decoder.bufferedByteCount == 0)
        }
    }
}
