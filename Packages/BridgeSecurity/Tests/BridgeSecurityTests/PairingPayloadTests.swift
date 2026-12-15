import Foundation
import Testing
@testable import BridgeSecurity

@Suite("Pairing link (ADR-013)")
struct PairingPayloadTests {
    let agentID = UUID(uuidString: "A6E1C1D2-0000-4000-8000-00000000A6E1")!
    let pin = SPKIPin(rawValue: Vectors.agentPin)!
    let code = PairingCode(bytes: Data(0..<16))!

    var valid: String {
        "macbridge://pair?v=1&n=Studio%20Mac&a=\(agentID.uuidString)&fp=\(Vectors.agentPin)&h=192.168.1.10,fe80::1%25en0&p=47800&c=\(code.text)"
    }

    @Test func parsesAValidLink() throws {
        let payload = try PairingPayload.parse(valid)
        #expect(payload.macName == "Studio Mac")
        #expect(payload.agentID == agentID)
        #expect(payload.agentPin == pin)
        #expect(payload.hosts == ["192.168.1.10", "fe80::1%en0"])
        #expect(payload.port == 47800)
        #expect(payload.code == code)
    }

    @Test func roundTrips() throws {
        let original = PairingPayload(macName: "Hari's Mac mini", agentID: agentID, agentPin: pin,
                                      hosts: ["10.0.0.5", "100.80.1.2"], port: 47800, code: code)
        #expect(try PairingPayload.parse(original.url.absoluteString) == original)
    }

    @Test func usbOffersMayCarryNoAddresses() throws {
        let offer = PairingPayload(macName: "Studio Mac", agentID: agentID, agentPin: pin, hosts: [], port: 47800, code: code)
        let parsed = try PairingPayload.parseUSBOffer(offer.usbOfferLink)
        #expect(parsed == offer && parsed.hosts.isEmpty)
        #expect(throws: PairingPayload.Refusal.missing("h"), "a QR code still needs an address") {
            try PairingPayload.parse(offer.usbOfferLink)
        }
        #expect(try PairingPayload.parseUSBOffer(valid).hosts.count == 2, "addresses still checked when present")
    }

    @Test func fragmentForm() throws {
        let fragment = valid.replacingOccurrences(of: "pair?", with: "pair#")
        #expect(try PairingPayload.parse(fragment).agentID == agentID)
    }

    @Test func builderLeavesOutDisallowedHosts() throws {
        let payload = PairingPayload(macName: "Mac", agentID: agentID, agentPin: pin,
                                     hosts: ["8.8.8.8", "192.168.1.10"], port: 1, code: code)
        #expect(try PairingPayload.parse(payload.url.absoluteString).hosts == ["192.168.1.10"])
    }

    @Test func nameIsSanitized() throws {
        let link = valid.replacingOccurrences(of: "n=Studio%20Mac", with: "n=%0AEvil%07" + String(repeating: "x", count: 100))
        let name = try PairingPayload.parse(link).macName
        #expect(name.count == 64 && name.hasPrefix("Evil") && !name.contains("\n"))
        let missing = valid.replacingOccurrences(of: "n=Studio%20Mac&", with: "")
        #expect(try PairingPayload.parse(missing).macName == "Mac")
    }

    func refusal(_ link: String) -> PairingPayload.Refusal? {
        do {
            _ = try PairingPayload.parse(link)
            return nil
        } catch {
            return error
        }
    }

    @Test func refusals() {
        let v = valid
        #expect(refusal("https://pair?v=1") == .notAPairingLink)
        #expect(refusal("macbridge://other?v=1") == .notAPairingLink)
        #expect(refusal("macbridge-spike://s1?v=1") == .notAPairingLink)
        #expect(refusal(v.replacingOccurrences(of: "v=1", with: "v=2")) == .unsupportedVersion("2"))
        #expect(refusal(v.replacingOccurrences(of: "&fp=\(Vectors.agentPin)", with: "")) == .missing("fp"))
        #expect(refusal(v.replacingOccurrences(of: Vectors.agentPin, with: "short")) == .invalid("fp"))
        #expect(refusal(v.replacingOccurrences(of: agentID.uuidString, with: "not-a-uuid")) == .invalid("a"))
        #expect(refusal(v.replacingOccurrences(of: code.text, with: "AAAA")) == .invalid("c"))
        #expect(refusal(v.replacingOccurrences(of: "p=47800", with: "p=0")) == .invalid("p"))
        #expect(refusal(v.replacingOccurrences(of: "p=47800", with: "p=70000")) == .invalid("p"))
        #expect(refusal(v.replacingOccurrences(of: "192.168.1.10", with: "8.8.8.8")) == .addressNotAllowed("8.8.8.8"))
        #expect(refusal(v.replacingOccurrences(of: "192.168.1.10", with: "evil.example.com")) == .addressNotAllowed("evil.example.com"))
        let nine = Array(repeating: "10.0.0.1", count: 9).joined(separator: ",")
        #expect(refusal(v.replacingOccurrences(of: "192.168.1.10,fe80::1%25en0", with: nine)) == .tooManyHosts)
        #expect(refusal(v + "&p=1") == .invalid("p appears twice"))
        #expect(refusal("macbridge://pair?" + String(repeating: "a", count: 3000)) == .notAPairingLink)
    }
}

/// Real Keychain round trip. Off by default (a CI Keychain can be locked and
/// hang); run locally with MACBRIDGE_KEYCHAIN_TESTS=1. `swift test` is
/// unsigned, so it uses the macOS file Keychain; the data-protection path is
/// covered by spike S2's signed app.
@Suite("KeychainIdentityStore", .enabled(if: ProcessInfo.processInfo.environment["MACBRIDGE_KEYCHAIN_TESTS"] == "1"))
struct KeychainIdentityStoreTests {
    let store = KeychainIdentityStore(keychain: .file)
    let label = "com.macbridge.tests.identity.\(UUID().uuidString)"

    @Test func createLoadDelete() throws {
        defer { store.delete(label: label) }
        #expect(try store.load(label: label) == nil)
        // Unsigned test process: the Secure Enclave isn't available, so this must fall back.
        let created = try store.create(label: label, commonName: "Test", preferSecureEnclave: true)
        #expect(created.storage == .software)
        let loaded = try #require(try store.load(label: label))
        #expect(loaded.pin == created.pin)
        store.delete(label: label)
        #expect(try store.load(label: label) == nil)
    }
}
