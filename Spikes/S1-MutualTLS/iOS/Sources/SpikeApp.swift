import MutualTLSKit
import os
import SwiftUI
import UIKit

/// S1 on a real iPhone/iPad: create a device identity (Keychain or Secure
/// Enclave), connect to `mtls server` on the Mac with the Mac's pin, and
/// measure handshakes.
///
/// Every result is also written to the console as a line starting with
/// "[S1]". In Xcode's console, type `[S1]` in the filter field to hide the
/// system noise.
@main
struct S1SpikeApp: App {
    var body: some Scene {
        WindowGroup { SpikeView() }
    }
}

private let logger = Logger(subsystem: "com.macbridge.spike.s1", category: "S1")

@MainActor
@Observable
final class SpikeModel {
    var host = "192.168.1.10"
    var hosts: [String] = []
    var macName = ""
    var port = "47900"
    var macPin = ""
    var storage: KeyStorage = .secureEnclave
    var identity: SpikeIdentity?
    var log: [String] = []
    var busy = false

    func record(_ line: String) {
        log.insert(line, at: 0)
        logger.notice("[S1] \(line, privacy: .public)")
    }

    func createIdentity() {
        do {
            let id = try IdentityFactory.create(
                label: "macbridge.spike.device", commonName: UIDevice.current.name, storage: storage
            )
            identity = id
            record("Identity created (\(storage.rawValue)). Device pin: \(id.spki)")
        } catch {
            identity = nil
            record("Identity (\(storage.rawValue)) FAILED: \(error)")
        }
    }

    /// Fills the fields from a scanned QR code (or opened link), makes sure a
    /// device identity exists, and connects, trying each of the Mac's addresses.
    func scanAndConnect(_ code: String) async {
        guard let link = PairingLink.parse(code) else {
            record("Not a MacBridge spike QR code: \(code.prefix(60))")
            return
        }
        macName = link.macName
        hosts = link.hosts
        host = link.hosts[0]
        port = String(link.port)
        macPin = link.pin
        record("Scanned \(link.macName): \(link.hosts.joined(separator: ", ")) port \(link.port)")
        if identity == nil { createIdentity() }
        guard identity != nil else { return }
        for candidate in link.hosts {
            host = candidate
            if await run(times: 1) { return }
        }
    }

    /// - Parameter withoutIdentity: deliberately connect with no device certificate (must be refused).
    /// - Returns: whether the last attempt was accepted.
    @discardableResult
    func run(times: Int, withoutIdentity: Bool = false) async -> Bool {
        guard let portNumber = UInt16(port) else { record("Bad port: \(port)"); return false }
        let pin = macPin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pin.isEmpty else { record("Enter or paste the Mac pin first."); return false }
        let clientIdentity = withoutIdentity ? nil : identity
        if !withoutIdentity && clientIdentity == nil {
            record("No device identity. Tap Create identity first.")
            return false
        }
        let label = withoutIdentity ? "no identity" : (clientIdentity?.storage.rawValue ?? "?")

        busy = true
        defer { busy = false }
        var handshakes: [Double] = []
        var lastAccepted = false
        for i in 1...times {
            let r = await SpikeClient.roundTrip(
                host: host, port: portNumber, identity: clientIdentity, serverPin: pin
            )
            lastAccepted = r.succeeded
            if r.succeeded, let h = r.handshakeMs { handshakes.append(h) }
            if times == 1 || !r.succeeded {
                record("[\(label)] \(host) #\(i) \(r.succeeded ? "ACCEPTED" : "REFUSED") handshake \(fmt(r.handshakeMs)), round trip \(fmt(r.roundTripMs)): \(r.detail)")
            }
        }
        if times > 1 {
            handshakes.sort()
            let median = handshakes.isEmpty ? nil : handshakes[handshakes.count / 2]
            record("[\(label)] \(handshakes.count)/\(times) accepted, median handshake \(fmt(median))")
        }
        return lastAccepted
    }

    private func fmt(_ v: Double?) -> String { v.map { String(format: "%.1f ms", $0) } ?? "–" }
}

struct SpikeView: View {
    private enum Field: Hashable { case host, port, pin }

    @State private var model = SpikeModel()
    @State private var showScanner = false
    @FocusState private var focused: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan Mac QR and connect", systemImage: "qrcode.viewfinder")
                            .font(.headline)
                    }
                    .disabled(model.busy)
                } footer: {
                    Text("On the Mac run `mtls server`, then scan the QR code it prints. A device identity is created if needed (\(model.storage.rawValue)).")
                }
                Section(model.macName.isEmpty ? "Mac (run: mtls server)" : "Mac: \(model.macName)") {
                    if model.hosts.count > 1 {
                        Picker("Address", selection: $model.host) {
                            ForEach(model.hosts, id: \.self) { Text($0).tag($0) }
                        }
                    }
                    TextField("Host", text: $model.host)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focused, equals: .host)
                        .submitLabel(.next)
                        .onSubmit { focused = .port }
                    TextField("Port", text: $model.port)
                        .keyboardType(.numberPad)
                        .focused($focused, equals: .port)
                    TextField("Mac pin", text: $model.macPin, axis: .vertical)
                        .font(.footnote.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focused, equals: .pin)
                        .submitLabel(.done)
                        .onSubmit { focused = nil }
                        // A multi-line field may insert a newline on Return instead of
                        // submitting: treat that newline as "Done".
                        .onChange(of: model.macPin) { _, newValue in
                            if newValue.contains(where: \.isNewline) {
                                model.macPin = newValue.filter { !$0.isNewline }
                                focused = nil
                            }
                        }
                    // System paste button: no "Allow Paste" prompt, works with Universal Clipboard.
                    PasteButton(payloadType: String.self) { strings in
                        let value = strings.first ?? ""
                        Task { @MainActor in model.macPin = value }
                    }
                }
                Section {
                    Picker("Key storage", selection: $model.storage) {
                        ForEach(KeyStorage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Button("Create identity") { model.createIdentity() }
                    if let id = model.identity {
                        LabeledContent("Current", value: id.storage.rawValue)
                        Text(id.spki).font(.footnote.monospaced()).textSelection(.enabled)
                        Button("Copy device pin") { UIPasteboard.general.string = id.spki }
                    }
                } header: {
                    Text("Device identity")
                } footer: {
                    Text(model.identity == nil
                         ? "No identity yet: create one before connecting."
                         : "Creating a new identity replaces the current one.")
                }
                Section("Run") {
                    Button("Connect once") { Task { await model.run(times: 1) } }
                        .disabled(model.identity == nil)
                    Button("Measure 20 handshakes") { Task { await model.run(times: 20) } }
                        .disabled(model.identity == nil)
                    Button("Connect WITHOUT identity (must be refused)") {
                        Task { await model.run(times: 1, withoutIdentity: true) }
                    }
                }
                .disabled(model.busy)
                Section("Log (newest first)") {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("S1 Mutual TLS")
            .sheet(isPresented: $showScanner) {
                NavigationStack {
                    QRScannerView(
                        onCode: { code in
                            showScanner = false
                            Task { await model.scanAndConnect(code) }
                        },
                        onError: { message in
                            showScanner = false
                            model.record("Scanner: \(message)")
                        }
                    )
                    .ignoresSafeArea()
                    .navigationTitle("Scan the QR in the Mac terminal")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showScanner = false }
                        }
                    }
                }
            }
            // Fallback: the system Camera app opens macbridge-spike:// links here.
            .onOpenURL { url in Task { await model.scanAndConnect(url.absoluteString) } }
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = nil }
                        .fontWeight(.semibold)
                }
            }
        }
    }
}
