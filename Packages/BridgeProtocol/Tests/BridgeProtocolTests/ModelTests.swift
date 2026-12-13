import Foundation
import Testing
@testable import BridgeProtocol

@Suite("Models")
struct ModelTests {
    @Test func moduleIsLinked() {
        #expect(BridgeProtocolModule.name == "BridgeProtocol")
    }

    @Test func identifiersEncodeAsPlainStrings() throws {
        let data = try BridgeJSON.encoder().encode([OperationID.sessionHello])
        #expect(String(decoding: data, as: UTF8.self) == #"["session.hello"]"#)
    }

    @Test func datesUseMillisecondsAndAcceptWholeSeconds() throws {
        let date = Date(timeIntervalSince1970: 1_765_620_000.25)
        let data = try BridgeJSON.encoder().encode([date])
        #expect(String(decoding: data, as: UTF8.self) == #"["2025-12-13T10:00:00.250Z"]"#)
        let whole = try BridgeJSON.decoder().decode([Date].self, from: Data(#"["2025-12-13T10:00:00Z"]"#.utf8))
        #expect(whole[0].timeIntervalSince1970 == 1_765_620_000)
    }

    @Test(arguments: [
        (1...1, 1...1, 1 as Int?), (1...3, 2...5, 3), (1...1, 2...2, nil), (2...4, 1...2, 2),
    ])
    func versionNegotiation(_ companion: ClosedRange<Int>, _ agent: ClosedRange<Int>, _ expected: Int?) {
        #expect(VersionRange(companion).highestCommon(with: agent) == expected)
    }

    @Test func unknownAvailabilityAndTierFallBack() throws {
        let json = #"{"id":"x.y","version":1,"availability":"quantum","apiTier":"telepathy","requiresConfirmation":false,"allowedWhileLocked":true}"#
        let descriptor = try BridgeJSON.decoder().decode(CapabilityDescriptor.self, from: Data(json.utf8))
        #expect(descriptor.availability == .unsupported)
        #expect(descriptor.apiTier == .undocumented)
    }

    @Test func requestWithoutBodyIsAnswerable() throws {
        let frame = Data(#"{"v":1,"id":"77777777-7777-4777-8777-777777777777","kind":"request","op":"capabilities.list","sentAt":"2026-12-13T10:00:00.000Z"}"#.utf8)
        do {
            _ = try OperationRegistry.v1.decode(frame)
            Issue.record("accepted a request without a body")
        } catch {
            #expect(error.code == .invalidBody)
            #expect(error.answerable)
        }
    }

    @Test func builtEnvelopesDecode() throws {
        let request = Envelope.request(.capabilitiesList, Empty())
        let decoded = try OperationRegistry.v1.decode(BridgeJSON.encode(request))
        let response = Envelope.response(to: decoded.header, CapabilityList(capabilities: []))
        let decodedResponse = try OperationRegistry.v1.decode(BridgeJSON.encode(response))
        #expect(decodedResponse.header.re == request.id)
        let failure = Envelope.errorResponse(to: decoded.header, WireError(code: .rateLimited, message: "Slow down", retryable: true))
        #expect(try OperationRegistry.v1.decode(BridgeJSON.encode(failure)).header.error?.retryable == true)
        #expect(try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.goodbye(.userSwitched))).body(as: Goodbye.self)?.reason == .userSwitched)
        #expect(try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.heartbeat(agentTime: Date()))).body(as: Heartbeat.self)?.agentTime != nil)
        #expect(try OperationRegistry.v1.decode(BridgeJSON.encode(Envelope.cancel(request.id))).header.re == request.id)
    }
}
