import AppKit
import IOKit
import LabTLS
import Observation
import Security
import SwiftUI

/// S2: can the agent keep its key in the data-protection Keychain ("this device
/// only"), and in the Mac's Secure Enclave, and use it for TLS? (docs 6.10, R-29)
///
/// `open LabKeyStorage.app --args --autorun --quit` runs everything, writes
/// ~/Library/Application Support/MacBridgeLab/s2-result.txt and quits.
@main
struct LabKeyStorageApp: App {
    @State private var runner = CheckRunner()

    var body: some Scene {
        WindowGroup("S2 Key Storage") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button("Run checks") { Task { await runner.runAll() } }
                        .disabled(runner.running)
                    if runner.running { ProgressView().controlSize(.small) }
                    Spacer()
                    Text(CheckRunner.resultURL.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                ScrollView {
                    Text(runner.lines.joined(separator: "\n"))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
            .frame(minWidth: 760, minHeight: 520)
            .task {
                let arguments = CommandLine.arguments
                guard arguments.contains("--autorun") else { return }
                await runner.runAll()
                if arguments.contains("--quit") { NSApp.terminate(nil) }
            }
        }
    }
}

@MainActor
@Observable
final class CheckRunner {
    private(set) var lines: [String] = []
    private(set) var running = false

    static var resultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacBridgeLab/s2-result.txt")
    }

    private func log(_ line: String) { lines.append(line) }

    func runAll() async {
        running = true
        lines = []
        defer { running = false; save() }

        let os = ProcessInfo.processInfo.operatingSystemVersion
        log("S2 Mac key storage, \(Date().formatted(date: .abbreviated, time: .standard))")
        log("macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), bundle \(Bundle.main.bundleIdentifier ?? "?")")
        log("")

        // 1. Hardware binding.
        if let uuid = Self.platformUUID() {
            log("[uuid] IOPlatformUUID readable: \(uuid.prefix(8))… (\(uuid.count) chars)  PASS")
        } else {
            log("[uuid] IOPlatformUUID NOT readable  FAIL")
        }
        log("")

        // 2. Keys: create, attributes, signing speed.
        var made: [LabIdentity] = []
        let variants: [(KeychainKind, KeyStorage)] = [(.file, .software), (.dataProtection, .software), (.dataProtection, .secureEnclave)]
        for (keychain, storage) in variants {
            let label = "macbridge.lab.keystorage.\(keychain.rawValue).\(storage.rawValue)"
            let start = DispatchTime.now()
            do {
                let identity = try IdentityFactory.create(label: label, commonName: "S2 \(storage.rawValue)", storage: storage, keychain: keychain)
                made.append(identity)
                let createMs = Self.ms(since: start)
                let accessible = Self.accessibleAttribute(label: label, keychain: keychain)
                let signing = Self.medianSignMs(identity.privateKey)
                log("[key] \(keychain.rawValue)/\(storage.rawValue): created in \(Self.f(createMs)); accessible=\(accessible); sign median \(signing.map(Self.f) ?? "FAILED")")
            } catch {
                log("[key] \(keychain.rawValue)/\(storage.rawValue): FAILED: \(error)")
            }
        }
        log("")

        // 3. TLS loopback with data-protection identities.
        let client = made.first { $0.keychain == .dataProtection && $0.storage == .software }
        for (index, server) in made.filter({ $0.keychain == .dataProtection }).enumerated() {
            guard let client else { log("[tls] no data-protection client identity; skipped"); break }
            await tlsCheck(server: server, client: client, port: UInt16(47913 + index))
        }
        log("")

        // 4. Persistence across launches.
        persistenceCheck()
        log("")

        for identity in made { IdentityFactory.delete(label: identity.label, keychain: identity.keychain) }
        log("Temporary keys removed. Results: \(Self.resultURL.path)")
    }

    private func tlsCheck(server: LabIdentity, client: LabIdentity, port: UInt16) async {
        let name = "server \(server.storage.rawValue) (data protection), client software (data protection)"
        do {
            let listener = try LabServer(port: port, identity: server, allowed: [client.spki])
            try await listener.start()
            defer { listener.stop() }
            var handshakes: [Double] = []
            var failures: [String] = []
            for _ in 0..<10 {
                let r = await LabClient.roundTrip(host: "127.0.0.1", port: port, identity: client, serverPin: server.spki)
                if r.succeeded, let h = r.handshakeMs { handshakes.append(h) } else { failures.append(r.detail) }
            }
            handshakes.sort()
            let median = handshakes.isEmpty ? nil : handshakes[handshakes.count / 2]
            let pinSeen = listener.clientPins.allSatisfy { $0 == client.spki } && !listener.clientPins.isEmpty
            let ok = handshakes.count == 10 && pinSeen
            log("[tls] \(name): \(handshakes.count)/10 accepted, median handshake \(median.map(Self.f) ?? "–"), server saw client pin: \(pinSeen)  \(ok ? "PASS" : "FAIL")")
            if let first = failures.first { log("      first failure: \(first)") }
        } catch {
            log("[tls] \(name): FAILED to start: \(error)")
        }
    }

    private func persistenceCheck() {
        let label = "macbridge.lab.keystorage.persist"
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrLabel as String: label,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnRef as String: true,
        ]
        var result: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess {
            log("[persist] data-protection key from an earlier launch found  PASS")
            return
        }
        do {
            _ = try IdentityFactory.create(label: label, commonName: "S2 persist", storage: .software, keychain: .dataProtection)
            log("[persist] key created now; run again to check it survives a relaunch")
        } catch {
            log("[persist] could not create: \(error)  FAIL")
        }
    }

    private func save() {
        let url = Self.resultURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Helpers

    static func platformUUID() -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }

    /// kSecAttrAccessible as stored ("cku" = after first unlock, this device only).
    static func accessibleAttribute(label: String, keychain: KeychainKind) -> String {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrLabel as String: label,
            kSecReturnAttributes as String: true,
        ]
        if keychain == .dataProtection { query[kSecUseDataProtectionKeychain as String] = true }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let attributes = result as? [String: Any]
        else { return "?" }
        let value = attributes[kSecAttrAccessible as String] as? String ?? "none"
        let meaning: [String: String] = [
            "cku": "afterFirstUnlock, thisDeviceOnly", "ck": "afterFirstUnlock",
            "aku": "whenUnlocked, thisDeviceOnly", "ak": "whenUnlocked", "akpu": "whenPasscodeSet, thisDeviceOnly",
        ]
        return meaning[value].map { "\(value) (\($0))" } ?? value
    }

    static func medianSignMs(_ key: SecKey?) -> Double? {
        guard let key else { return nil }
        let data = Data("MacBridge S2 signing test".utf8) as CFData
        var times: [Double] = []
        for _ in 0..<20 {
            let start = DispatchTime.now()
            var error: Unmanaged<CFError>?
            guard SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, data, &error) != nil else { return nil }
            times.append(ms(since: start))
        }
        times.sort()
        return times[times.count / 2]
    }

    static func ms(since start: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
    }

    static func f(_ value: Double) -> String { String(format: "%.1f ms", value) }
}
