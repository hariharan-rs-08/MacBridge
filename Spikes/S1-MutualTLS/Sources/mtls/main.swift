import Foundation
import MutualTLSKit
import Security

// mtls selftest                      all loopback cases, exit 0 if every case behaves as expected
// mtls server [--port N] [--allow PIN]...   long-running server for the iPhone app
// mtls client --host H --port N --pin PIN   one round trip with a fresh client identity

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())

func value(_ flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

func values(_ flag: String) -> [String] {
    arguments.indices.filter { arguments[$0] == flag && $0 + 1 < arguments.count }.map { arguments[$0 + 1] }
}

func ms(_ value: Double?) -> String { value.map { String(format: "%.1f ms", $0) } ?? "–" }

func selftest() async throws -> Bool {
    let port: UInt16 = 47911
    let server = try IdentityFactory.create(label: "macbridge.spike.server", commonName: "Spike Mac", storage: .software)
    let paired = try IdentityFactory.create(label: "macbridge.spike.paired", commonName: "Spike iPhone A", storage: .software)
    let stranger = try IdentityFactory.create(label: "macbridge.spike.stranger", commonName: "Spike iPhone B", storage: .software)
    defer { for id in [server, paired, stranger] { IdentityFactory.delete(label: id.label) } }

    // Cross-check the pin with openssl (independent SPKI extraction).
    let derURL = FileManager.default.temporaryDirectory.appendingPathComponent("mtls-server.der")
    try SPKI.der(of: server.certificate).write(to: derURL)

    print("Server pin: \(server.spki)")
    print("Server certificate DER: \(derURL.path)")

    let listener = try SpikeServer(port: port, identity: server, allowed: [paired.spki])
    try await listener.start()
    defer { listener.stop() }

    struct Case { let name: String; let identity: SpikeIdentity?; let pin: String; let expect: Bool }
    let cases = [
        Case(name: "Paired device, correct Mac pin", identity: paired, pin: server.spki, expect: true),
        Case(name: "Wrong Mac pin (impostor Mac)", identity: paired, pin: stranger.spki, expect: false),
        Case(name: "Unknown device certificate", identity: stranger, pin: server.spki, expect: false),
        Case(name: "No device certificate", identity: nil, pin: server.spki, expect: false),
    ]

    var allOK = true
    print("\n| Case | Expected | Result | Handshake | Round trip | Detail |")
    print("|---|---|---|---|---|---|")
    for c in cases {
        let r = await SpikeClient.roundTrip(host: "127.0.0.1", port: port, identity: c.identity, serverPin: c.pin)
        let ok = r.succeeded == c.expect
        allOK = allOK && ok
        let detail = r.detail.replacingOccurrences(of: "|", with: "/").prefix(90)
        print("| \(c.name) | \(c.expect ? "accept" : "refuse") | \(ok ? "PASS" : "FAIL") (\(r.succeeded ? "accepted" : "refused")) | \(ms(r.handshakeMs)) | \(ms(r.roundTripMs)) | \(detail) |")
    }

    let serverSawPairedPin = listener.clientPins == [paired.spki]
    allOK = allOK && serverSawPairedPin
    print("\nServer read the client's pin from the TLS session: \(serverSawPairedPin ? "PASS" : "FAIL") \(listener.clientPins)")

    var handshakes: [Double] = []
    for _ in 0..<20 {
        let r = await SpikeClient.roundTrip(host: "127.0.0.1", port: port, identity: paired, serverPin: server.spki)
        if r.succeeded, let h = r.handshakeMs { handshakes.append(h) }
    }
    handshakes.sort()
    if !handshakes.isEmpty {
        let median = handshakes[handshakes.count / 2]
        let p95 = handshakes[min(handshakes.count - 1, Int(Double(handshakes.count) * 0.95))]
        print(String(format: "Loopback handshake over %d runs: median %.1f ms, p95 %.1f ms", handshakes.count, median, p95))
    }
    return allOK
}

do {
    switch arguments.first {
    case "selftest":
        let ok = try await selftest()
        print(ok ? "\nSELFTEST PASSED" : "\nSELFTEST FAILED")
        exit(ok ? 0 : 1)

    case "signtest":
        let identity = try IdentityFactory.create(label: "macbridge.spike.sign", commonName: "Sign test", storage: .software)
        defer { IdentityFactory.delete(label: identity.label) }
        var key: SecKey?
        let status = SecIdentityCopyPrivateKey(identity.identity, &key)
        print("SecIdentityCopyPrivateKey: \(status)")
        let start = Date()
        var error: Unmanaged<CFError>?
        let signature = SecKeyCreateSignature(key!, .ecdsaSignatureMessageX962SHA256, Data("x".utf8) as CFData, &error)
        print("signature: \(signature != nil ? "ok" : "failed \(String(describing: error?.takeRetainedValue()))") in \(Date().timeIntervalSince(start)) s")
        exit(0)

    case "server":
        let port = UInt16(value("--port") ?? "47900") ?? 47900
        let allowed = values("--allow")
        let identity = try IdentityFactory.create(label: "macbridge.spike.server", commonName: "Spike Mac", storage: .software)
        let server = try SpikeServer(port: port, identity: identity, allowed: allowed.isEmpty ? nil : Set(allowed))
        try await server.start()
        print("Listening on port \(port). Mac pin (enter on the iPhone):\n\(identity.spki)")
        print(allowed.isEmpty ? "Accepting any client certificate (pairing mode)." : "Accepting only: \(allowed)")
        var seen = 0
        while true {
            try await Task.sleep(for: .seconds(1))
            let pins = server.clientPins
            for pin in pins.dropFirst(seen) { print("Client completed round trip, pin \(pin)") }
            seen = pins.count
        }

    case "client":
        guard let host = value("--host"), let pin = value("--pin") else {
            print("usage: mtls client --host H [--port N] --pin PIN"); exit(2)
        }
        let port = UInt16(value("--port") ?? "47900") ?? 47900
        let identity = try IdentityFactory.create(label: "macbridge.spike.client", commonName: "Spike client", storage: .software)
        defer { IdentityFactory.delete(label: identity.label) }
        print("Client pin: \(identity.spki)")
        let r = await SpikeClient.roundTrip(host: host, port: port, identity: identity, serverPin: pin)
        print("\(r.succeeded ? "OK" : "FAILED"): handshake \(ms(r.handshakeMs)), round trip \(ms(r.roundTripMs)): \(r.detail)")
        exit(r.succeeded ? 0 : 1)

    default:
        print("usage: mtls selftest | server [--port N] [--allow PIN]... | client --host H [--port N] --pin PIN")
        exit(2)
    }
} catch {
    print("Error: \(error)")
    exit(1)
}
