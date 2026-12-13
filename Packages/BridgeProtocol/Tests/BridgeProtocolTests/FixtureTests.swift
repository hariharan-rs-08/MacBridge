import Foundation
import Testing
@testable import BridgeProtocol

/// Fixtures pin the wire shape of protocol v1 (docs 4.2, 9.7). Changing a
/// message without updating its fixture fails these tests.
enum Fixtures {
    static var directory: URL {
        Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent("v1")
    }

    static func data(_ name: String, invalid: Bool = false) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent((invalid ? "invalid/" : "") + name + ".json"))
    }

    static var validNames: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }
}

/// Re-encodes a decoded message with its concrete body type.
private func reencode(_ message: IncomingMessage) throws -> Data {
    func make<B: BridgeBody>(_ body: B?) throws -> Data {
        let h = message.header
        return try BridgeJSON.encode(Envelope<B>(
            v: h.v, id: h.id, kind: h.kind, op: h.op, re: h.re, stream: h.stream, seq: h.seq, idem: h.idem,
            deadlineMs: h.deadlineMs, sentAt: h.sentAt, body: body, error: h.error
        ))
    }
    if let body = message.body {
        // Heartbeats without a body decode to an empty Heartbeat; keep them bodiless.
        if message.header.kind == .heartbeat, !message.header.hasBody { return try make(Optional<Heartbeat>.none) }
        return try make(body)
    }
    return try make(Optional<Empty>.none)
}

private func jsonObject(_ data: Data) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
}

@Suite("Fixtures: valid messages")
struct ValidFixtureTests {
    @Test(arguments: Fixtures.validNames)
    func decodes(_ name: String) throws {
        let data = try Fixtures.data(name)
        _ = try OperationRegistry.v1.decode(data)
    }

    @Test(arguments: Fixtures.validNames.filter { !$0.contains("extra-fields") })
    func roundTripsExactly(_ name: String) throws {
        let data = try Fixtures.data(name)
        let message = try OperationRegistry.v1.decode(data)
        let again = try reencode(message)
        #expect(try jsonObject(again) == jsonObject(data), "\(name) changed in a round trip:\n\(String(decoding: again, as: UTF8.self))")
    }

    @Test func everyOperationHasRequestAndResponseFixtures() {
        let names = Set(Fixtures.validNames)
        for op in OperationRegistry.v1.operations {
            #expect(names.contains("\(op).request"), "missing fixture \(op).request.json")
            #expect(names.contains("\(op).response"), "missing fixture \(op).response.json")
        }
    }

    @Test func bodiesHaveTheirTypes() throws {
        let hello = try OperationRegistry.v1.decode(Fixtures.data("session.hello.request"))
        #expect(hello.body(as: Hello.self)?.locale == "en-IN")
        let welcome = try #require(try OperationRegistry.v1.decode(Fixtures.data("session.hello.response")).body(as: Welcome.self))
        #expect(welcome.capabilities.count == 3)
        #expect(welcome.capabilities[2].requiresConfirmation)
        let result = try #require(try OperationRegistry.v1.decode(Fixtures.data("pair.result.response")).body(as: PairResult.self))
        #expect(result.usbLinkKey.count == 32)
    }

    @Test func extraFieldsAreIgnored() throws {
        let message = try OperationRegistry.v1.decode(Fixtures.data("extra-fields.request"))
        #expect(message.body(as: Empty.self) != nil)
    }

    @Test func errorResponseHasNoBody() throws {
        let message = try OperationRegistry.v1.decode(Fixtures.data("pair.result.error"))
        #expect(message.body == nil)
        #expect(message.header.error?.code == .pairRejected)
    }

    @Test func unknownGoodbyeReasonIsKept() throws {
        let goodbye = try #require(try OperationRegistry.v1.decode(Fixtures.data("goodbye.unknown-reason")).body(as: Goodbye.self))
        #expect(goodbye.reason == .unknown("updating"))
    }
}

@Suite("Fixtures: invalid messages")
struct InvalidFixtureTests {
    func error(_ name: String) throws -> ProtocolError? {
        let frame = try Fixtures.data(name, invalid: true)
        do {
            _ = try OperationRegistry.v1.decode(frame)
            return nil
        } catch {
            return error
        }
    }

    @Test func unknownOperationIsAnswerable() throws {
        let e = try #require(try error("unknown-operation"))
        #expect(e.code == .unknownOperation)
        #expect(e.answerable)
    }

    @Test func missingRequiredFieldIsAnswerableInvalidBody() throws {
        let e = try #require(try error("missing-required-field"))
        #expect(e.code == .invalidBody)
        #expect(e.answerable)
        if case let .invalidBody(_, _, detail) = e { #expect(detail.contains("locale")) }
    }

    @Test(arguments: ["response-with-body-and-error", "unknown-kind", "request-without-op",
                      "unsupported-envelope-version", "event-for-non-subscription", "not-json"])
    func violationsCloseTheSession(_ name: String) throws {
        let e = try #require(try error(name), "\(name) was accepted")
        #expect(e.code == .protocolViolation)
        #expect(!e.answerable)
    }
}
