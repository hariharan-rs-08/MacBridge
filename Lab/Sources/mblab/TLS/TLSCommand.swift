import Foundation
import LabTLS
import Security

/// S1: mutual TLS with pinned self-signed keys.
enum TLSCommand {
    static func run(_ arguments: [String]) async {
        // mblab tls selftest                      all loopback cases, exit 0 if every case behaves as expected
        // mblab tls server [--port N] [--allow PIN]... [--host ADDR]... [--qr large|compact|none] [--open-qr]
        //                                           long-running server for the iPhone app; prints a QR code
        //                                           and saves it as a PNG (--open-qr shows it in Preview)
        // mblab tls qrtest                               checks the terminal QR decodes back to the same link
        // mblab tls client --host H --port N --pin PIN   one round trip with a fresh client identity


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
            let server = try IdentityFactory.create(label: "macbridge.lab.server", commonName: "Lab Mac", storage: .software)
            let paired = try IdentityFactory.create(label: "macbridge.lab.paired", commonName: "Lab iPhone A", storage: .software)
            let stranger = try IdentityFactory.create(label: "macbridge.lab.stranger", commonName: "Lab iPhone B", storage: .software)
            defer { for id in [server, paired, stranger] { IdentityFactory.delete(label: id.label, keychain: id.keychain) } }

            // Cross-check the pin with openssl (independent SPKI extraction).
            let derURL = FileManager.default.temporaryDirectory.appendingPathComponent("mblab-tls-server.der")
            try SPKI.der(of: server.certificate).write(to: derURL)

            print("Server pin: \(server.spki)")
            print("Server certificate DER: \(derURL.path)")

            let listener = try LabServer(port: port, identity: server, allowed: [paired.spki])
            try await listener.start()
            defer { listener.stop() }

            struct Case { let name: String; let identity: LabIdentity?; let pin: String; let expect: Bool }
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
                let r = await LabClient.roundTrip(host: "127.0.0.1", port: port, identity: c.identity, serverPin: c.pin)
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
                let r = await LabClient.roundTrip(host: "127.0.0.1", port: port, identity: paired, serverPin: server.spki)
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
                let identity = try IdentityFactory.create(label: "macbridge.lab.sign", commonName: "Sign test", storage: .software)
                defer { IdentityFactory.delete(label: identity.label) }
                var key: SecKey?
                let status = SecIdentityCopyPrivateKey(identity.identity, &key)
                print("SecIdentityCopyPrivateKey: \(status)")
                let start = Date()
                var error: Unmanaged<CFError>?
                let signature = SecKeyCreateSignature(key!, .ecdsaSignatureMessageX962SHA256, Data("x".utf8) as CFData, &error)
                print("signature: \(signature != nil ? "ok" : "failed \(String(describing: error?.takeRetainedValue()))") in \(Date().timeIntervalSince(start)) s")
                exit(0)

            case "qrtest":
                let link = PairingLink(macName: "Test Mac", hosts: ["192.168.1.20", "10.0.0.5"], port: 47900,
                                       pin: "BwEBhPrZOFB0flB9osMSRvyV7EtAm20IzWzi5LAGtIQ")
                guard let matrix = TerminalQR.matrix(for: link.url.absoluteString) else { print("QR generation failed"); exit(1) }
                print(TerminalQR.render(matrix, style: .large))
                let decoded = TerminalQR.decode(matrix)
                let parsed = decoded.flatMap(PairingLink.parse)
                print("Modules: \(matrix.count)x\(matrix.count) (with quiet zone)")
                print("Decoded: \(decoded ?? "nothing")")
                print("Round trip: \(parsed == link ? "PASS" : "FAIL")")
                for bad in ["https://evil.example/s1?p=1", "macbridge-lab://s1?v=1&h=1.2.3.4&p=0&fp=x", "macbridge-lab://s1?v=1&h=&p=47900&fp=\(link.pin)"] {
                    print("Rejects malformed link: \(PairingLink.parse(bad) == nil ? "PASS" : "FAIL") (\(bad.prefix(40))…)")
                }
                exit(parsed == link ? 0 : 1)

            case "server":
                let port = UInt16(value("--port") ?? "47900") ?? 47900
                let allowed = values("--allow")
                let identity = try IdentityFactory.create(label: "macbridge.lab.server", commonName: "Lab Mac", storage: .software)
                let server = try LabServer(port: port, identity: identity, allowed: allowed.isEmpty ? nil : Set(allowed))
                try await server.start()
                let hosts = values("--host").isEmpty ? LocalAddresses.privateIPv4() : values("--host")
                let macName = Host.current().localizedName ?? "Mac"
                let link = PairingLink(macName: macName, hosts: hosts, port: port, pin: identity.spki)
                let qrStyle = value("--qr") ?? "large"
                if !hosts.isEmpty, let matrix = TerminalQR.matrix(for: link.url.absoluteString) {
                    if let style = TerminalQR.Style(rawValue: qrStyle) {
                        print("\nScan with the S1 app (Scan Mac QR and connect):\n")
                        print(TerminalQR.render(matrix, style: style))
                    }
                    let png = FileManager.default.temporaryDirectory.appendingPathComponent("macbridge-s1-qr.png")
                    if TerminalQR.savePNG(matrix, to: png) {
                        print("QR image: \(png.path)\(arguments.contains("--open-qr") ? "" : "  (if the terminal code won't scan: --open-qr)")")
                        if arguments.contains("--open-qr") {
                            let open = Process()
                            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                            open.arguments = [png.path]
                            try? open.run()
                        }
                    }
                }
                print("Listening on port \(port) at \(hosts.isEmpty ? "(no private IPv4 address found)" : hosts.joined(separator: ", ")).")
                print("Mac pin: \(identity.spki)")
                print("Link:    \(link.url.absoluteString)")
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
                    print("usage: mblab tls client --host H [--port N] --pin PIN"); exit(2)
                }
                let port = UInt16(value("--port") ?? "47900") ?? 47900
                let identity = try IdentityFactory.create(label: "macbridge.lab.client", commonName: "Lab client", storage: .software)
                defer { IdentityFactory.delete(label: identity.label) }
                print("Client pin: \(identity.spki)")
                let r = await LabClient.roundTrip(host: host, port: port, identity: identity, serverPin: pin)
                print("\(r.succeeded ? "OK" : "FAILED"): handshake \(ms(r.handshakeMs)), round trip \(ms(r.roundTripMs)): \(r.detail)")
                exit(r.succeeded ? 0 : 1)

            default:
                print("usage: mblab tls selftest | signtest | qrtest | server [--port N] [--allow PIN]... [--host ADDR]... [--qr large|compact|none] [--open-qr] | client --host H [--port N] --pin PIN")
                exit(2)
            }
        } catch {
            print("Error: \(error)")
            exit(1)
        }
    }
}
