import MutualTLSKit
import SwiftUI
import UIKit

/// S1 on a real iPhone/iPad: create a device identity (Keychain or Secure
/// Enclave), connect to `mtls server` on the Mac with the Mac's pin, and
/// measure handshakes.
@main
struct S1SpikeApp: App {
    var body: some Scene {
        WindowGroup { SpikeView() }
    }
}

@MainActor
@Observable
final class SpikeModel {
    var host = "192.168.1.10"
    var port = "47900"
    var macPin = ""
    var storage: KeyStorage = .secureEnclave
    var identity: SpikeIdentity?
    var log: [String] = []
    var busy = false

    func createIdentity() {
        do {
            let id = try IdentityFactory.create(
                label: "macbridge.spike.device", commonName: UIDevice.current.name, storage: storage
            )
            identity = id
            log.insert("Identity created (\(storage.rawValue)). Device pin:\n\(id.spki)", at: 0)
        } catch {
            identity = nil
            log.insert("Identity (\(storage.rawValue)) FAILED: \(error)", at: 0)
        }
    }

    func run(times: Int) async {
        guard let portNumber = UInt16(port) else { log.insert("Bad port", at: 0); return }
        busy = true
        defer { busy = false }
        var handshakes: [Double] = []
        for i in 1...times {
            let r = await SpikeClient.roundTrip(
                host: host, port: portNumber, identity: identity, serverPin: macPin.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            if r.succeeded, let h = r.handshakeMs { handshakes.append(h) }
            if times == 1 || !r.succeeded {
                log.insert("#\(i) \(r.succeeded ? "OK" : "FAILED") handshake \(fmt(r.handshakeMs)), round trip \(fmt(r.roundTripMs)): \(r.detail)", at: 0)
            }
        }
        if times > 1 {
            handshakes.sort()
            let median = handshakes.isEmpty ? nil : handshakes[handshakes.count / 2]
            log.insert("\(handshakes.count)/\(times) OK, median handshake \(fmt(median)) [\(identity?.storage.rawValue ?? "no identity")]", at: 0)
        }
    }

    private func fmt(_ v: Double?) -> String { v.map { String(format: "%.1f ms", $0) } ?? "–" }
}

struct SpikeView: View {
    @State private var model = SpikeModel()

    var body: some View {
        NavigationStack {
            Form {
                Section("Mac (run: mtls server)") {
                    TextField("Host", text: $model.host).keyboardType(.numbersAndPunctuation)
                    TextField("Port", text: $model.port).keyboardType(.numberPad)
                    TextField("Mac pin", text: $model.macPin, axis: .vertical)
                        .font(.footnote.monospaced())
                    Button("Paste Mac pin") { model.macPin = UIPasteboard.general.string ?? "" }
                }
                Section("Device identity") {
                    Picker("Key storage", selection: $model.storage) {
                        ForEach(KeyStorage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Button("Create identity") { model.createIdentity() }
                    if let pin = model.identity?.spki {
                        Text(pin).font(.footnote.monospaced()).textSelection(.enabled)
                        Button("Copy device pin") { UIPasteboard.general.string = pin }
                    }
                }
                Section("Run") {
                    Button("Connect once") { Task { await model.run(times: 1) } }
                    Button("Connect without identity") {
                        let saved = model.identity
                        model.identity = nil
                        Task { await model.run(times: 1); model.identity = saved }
                    }
                    Button("Measure 20 handshakes") { Task { await model.run(times: 20) } }
                }
                .disabled(model.busy)
                Section("Log") {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("S1 Mutual TLS")
        }
    }
}
