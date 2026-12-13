import CryptoKit
import Foundation
import Security
import Testing
import X509
@testable import BridgeSecurity

/// Test-only keys (never used outside these tests). Their pins and the
/// comparison codes below were computed independently with openssl and
/// Python's hmac module, not with this package.
enum Vectors {
    static let agentKeyPEM = """
    -----BEGIN PRIVATE KEY-----
    MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgY5AeyCXVExKdiB/G
    hG/dpVQUTjsbqvP8vfrR1UFQqk2hRANCAAQZWvKJAlzdi6e10Pw/QbCoEgH/8t9l
    uHyzCX7z3BsGU/FmU9kjMPJDLdp6y9uZz70jyZiDVcI5fWRTwAYGNuVZ
    -----END PRIVATE KEY-----
    """
    static let deviceKeyPEM = """
    -----BEGIN PRIVATE KEY-----
    MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgEKVrNAYgUrPI4fAO
    aslX0YPKvV+njvtES2Haqn9kuc+hRANCAARiQVwpRh8Eh6CYcOjyzJqU6Uwc+CJM
    TxRJXDyD9aZV2Ug7Gdw3C3pLrnEWxx3H5ZYIlACSG+EVfxY/VEoXxtgx
    -----END PRIVATE KEY-----
    """
    // openssl ec -pubout -outform der | openssl dgst -sha256 -binary | base64url
    static let agentPin = "nNGk5BttkXGMNw0Z-gv6bgKgB1rNYvPwaBWAfii1T9I"
    static let devicePin = "lckcGyJhK-V0pDWHfGRqaQijwrx2Cpc8w7TatTZXIEM"

    static func key(_ pem: String) throws -> P256.Signing.PrivateKey {
        try P256.Signing.PrivateKey(pemRepresentation: pem)
    }
}

@Suite("SPKI pins")
struct PinTests {
    @Test func moduleIsLinked() {
        #expect(BridgeSecurityModule.name == "BridgeSecurity")
    }

    @Test func pinsMatchOpenSSL() throws {
        #expect(SPKIPin(publicKey: try Vectors.key(Vectors.agentKeyPEM).publicKey).rawValue == Vectors.agentPin)
        #expect(SPKIPin(publicKey: try Vectors.key(Vectors.deviceKeyPEM).publicKey).rawValue == Vectors.devicePin)
    }

    @Test func certificatePinEqualsKeyPin() throws {
        let key = try Vectors.key(Vectors.agentKeyPEM)
        let der = try CertificateFactory.selfSigned(signer: Certificate.PrivateKey(key), commonName: "Studio Mac")
        let certificate = try #require(SecCertificateCreateWithData(nil, der as CFData))
        #expect(SPKIPin(certificate: certificate)?.rawValue == Vectors.agentPin)
    }

    @Test func certificateIsSelfSignedForTLS() throws {
        let der = try CertificateFactory.selfSigned(signer: Certificate.PrivateKey(Vectors.key(Vectors.deviceKeyPEM)),
                                                    commonName: "Test iPhone")
        let certificate = try Certificate(derEncoded: Array(der))
        #expect(certificate.issuer == certificate.subject)
        #expect(certificate.notValidBefore < Date() && certificate.notValidAfter > Date().addingTimeInterval(9 * 365 * 86_400))
        let usage = try #require(try certificate.extensions.extendedKeyUsage)
        #expect(usage.contains(.serverAuth) && usage.contains(.clientAuth))
        #expect(try certificate.extensions.basicConstraints == .notCertificateAuthority)
    }

    @Test func pinParsing() {
        #expect(SPKIPin(rawValue: Vectors.agentPin) != nil)
        #expect(SPKIPin(rawValue: String(Vectors.agentPin.dropLast())) == nil)        // 42 characters
        #expect(SPKIPin(rawValue: Vectors.agentPin.replacingOccurrences(of: "-", with: "+")) == nil)
        #expect(SPKIPin(p256Point: Data(repeating: 4, count: 64)) == nil)
    }

    @Test func base64URL() {
        #expect(Base64URL.encode(Data([0xFB, 0xFF])) == "-_8")
        #expect(Base64URL.decode("-_8") == Data([0xFB, 0xFF]))
        #expect(Base64URL.decode("a") == nil)
        #expect(Base64URL.decode("a+b=") == nil)
    }
}

@Suite("Comparison code (ADR-013)")
struct ComparisonCodeTests {
    let agent = SPKIPin(rawValue: Vectors.agentPin)!
    let device = SPKIPin(rawValue: Vectors.devicePin)!

    @Test(arguments: [
        (Data(0..<16), true, "346530"),
        (Data(0..<16), false, "441069"),          // agent and device swapped
        (Data(repeating: 0xFF, count: 16), true, "074161"),
        (Data(repeating: 24, count: 16), true, "003655"),   // leading zeros kept
    ])
    func matchesPythonVectors(_ codeBytes: Data, _ agentFirst: Bool, _ expected: String) throws {
        let code = try #require(PairingCode(bytes: codeBytes))
        let result = agentFirst
            ? ComparisonCode.compute(code: code, agent: agent, device: device)
            : ComparisonCode.compute(code: code, agent: device, device: agent)
        #expect(result == expected)
    }

    @Test func alwaysSixDigits() {
        for _ in 0..<500 {
            let value = ComparisonCode.compute(code: .random(), agent: agent, device: device)
            #expect(value.count == 6 && value.allSatisfy(\.isNumber))
        }
    }
}

@Suite("Pairing code")
struct PairingCodeTests {
    @Test func textForm() throws {
        let code = try #require(PairingCode(bytes: Data(0..<16)))
        #expect(code.text == "AAECAwQFBgcICQoLDA0ODw")
        #expect(PairingCode(text: "AAECAwQFBgcICQoLDA0ODw") == code)
        #expect(PairingCode(text: "AAECAwQFBgcICQoLDA0OD") == nil)      // 21 characters
        #expect(PairingCode(bytes: Data(count: 15)) == nil)
    }

    @Test func randomCodesDiffer() {
        let codes = Set((0..<1000).map { _ in PairingCode.random().text })
        #expect(codes.count == 1000)
    }

    @Test func neverPrinted() {
        #expect("\(PairingCode.random())" == "PairingCode(redacted)")
    }

    @Test func matching() throws {
        let a = try #require(PairingCode(bytes: Data(0..<16)))
        let b = try #require(PairingCode(bytes: Data((0..<15) + [99])))
        #expect(a.matches(a) && !a.matches(b))
    }
}

@Suite("Address policy (FR-02)")
struct AddressPolicyTests {
    @Test(arguments: [
        "10.0.0.0", "10.255.255.255", "172.16.0.1", "172.31.255.255", "192.168.0.1", "192.168.255.255",
        "169.254.1.1", "100.64.0.1", "100.127.255.255",
        "fc00::1", "fd12:3456::1", "fe80::1", "fe80::1%en0", "febf::1",
    ])
    func allowed(_ address: String) {
        #expect(AddressPolicy.isAllowed(address), "\(address) should be allowed")
    }

    @Test(arguments: [
        "9.255.255.255", "11.0.0.0", "172.15.255.255", "172.32.0.0", "192.167.255.255", "192.169.0.1",
        "169.253.255.255", "100.63.255.255", "100.128.0.0", "8.8.8.8", "127.0.0.1", "0.0.0.0", "255.255.255.255",
        "fec0::1", "fe7f::1", "2001:db8::1", "::1", "::", "::ffff:192.168.1.1",
        "fd00::1%en0", "fe80::1%", "fe80::1%en0/x", "localhost", "mac.local", "192.168.1", "192.168.1.1.1",
        "192.168.001.1", "", " 192.168.1.1",
    ])
    func refused(_ address: String) {
        #expect(!AddressPolicy.isAllowed(address), "\(address) should be refused")
    }

    @Test func kinds() {
        #expect(AddressPolicy.classify("100.100.1.1") == .vpnIPv4)
        #expect(AddressPolicy.classify("fe80::1%en0") == .linkLocalIPv6)
        #expect(AddressPolicy.classify("fd00::1") == .uniqueLocalIPv6)
    }
}
