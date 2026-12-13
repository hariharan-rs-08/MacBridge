import BridgeSecurity
import Foundation
import Security

/// A TLS identity for tests, loaded from PKCS#12 into memory only
/// (`kSecImportToMemoryOnly`), so tests never touch a Keychain and can run
/// in CI.
public struct TestIdentity: @unchecked Sendable {
    public let identity: SecIdentity
    public let pin: SPKIPin
    public let name: String
}

public enum TestIdentities {
    public enum Name: String, Sendable, CaseIterable {
        case agent, device, stranger
    }

    public static func load(_ name: Name) -> TestIdentity {
        let base64: String
        switch name {
        case .agent: base64 = TestIdentityData.agent
        case .device: base64 = TestIdentityData.device
        case .stranger: base64 = TestIdentityData.stranger
        }
        let data = Data(base64Encoded: base64.replacingOccurrences(of: "\n", with: ""))!
        var items: CFArray?
        let options: [String: Any] = [
            kSecImportExportPassphrase as String: "test",
            kSecImportToMemoryOnly as String: true,
        ]
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &items)
        precondition(status == errSecSuccess, "test identity \(name) failed to load: \(status)")
        let item = (items as! [[String: Any]])[0]
        let identity = item[kSecImportItemIdentity as String] as! SecIdentity
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        return TestIdentity(identity: identity, pin: SPKIPin(certificate: certificate!)!, name: name.rawValue)
    }
}
