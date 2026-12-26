import CryptoKit
import Foundation
import Testing
@testable import AgentUSB

@Suite("usbmuxd protocol and pipe handshake (docs 7.4)")
struct UsbmuxTests {
    @Test func messagesRoundTrip() throws {
        var data = try Usbmux.encode(Usbmux.listen(), tag: 7)
        #expect(data.count > 16)
        #expect(data.prefix(4) == Data([UInt8(data.count & 0xFF), UInt8((data.count >> 8) & 0xFF), 0, 0]), "little-endian length")
        let decoded = try #require(try Usbmux.decode(&data))
        #expect(decoded.tag == 7 && decoded.payload["MessageType"] as? String == "Listen")
        #expect(data.isEmpty)
    }

    @Test func partialMessagesWait() throws {
        let full = try Usbmux.encode(Usbmux.listen(), tag: 1)
        var half = full.prefix(20)
        #expect(try Usbmux.decode(&half) == nil)
    }

    @Test func connectUsesNetworkByteOrder() {
        #expect(Usbmux.connect(deviceID: 3, port: 47810)["PortNumber"] as? Int == Int(UInt16(47810).bigEndian))
    }

    @Test func onlyUSBDevicesAreDialled() {
        #expect(Usbmux.usbDevice(in: ["MessageType": "Attached", "DeviceID": 5, "Properties": ["ConnectionType": "USB"]]) == 5)
        #expect(Usbmux.usbDevice(in: ["MessageType": "Attached", "DeviceID": 6, "Properties": ["ConnectionType": "Network"]]) == nil)
        #expect(Usbmux.detachedDevice(in: ["MessageType": "Detached", "DeviceID": 5]) == 5)
    }

    @Test func handshake() throws {
        let key = Data(repeating: 9, count: 32), nonce = Data(repeating: 4, count: 32), device = UUID()
        let hello = try #require(PipeHandshake.parseHello(PipeHandshake.hello(deviceID: device, nonce: nonce)))
        #expect(hello.deviceID == device && hello.nonce == nonce)
        let auth = PipeHandshake.auth(key: key, nonce: nonce)
        #expect(PipeHandshake.verify(auth, key: key, nonce: nonce))
        #expect(!PipeHandshake.verify(auth, key: Data(repeating: 8, count: 32), nonce: nonce))
        #expect(PipeHandshake.parseHello("MacBridge-USB 2 \(device.uuidString) 00") == nil)
        #expect(PipeHandshake.parseHello("MacBridge-USB 1 nope abcd") == nil)
    }

    @Test func pairingLines() throws {
        #expect(PipeHandshake.isPairHello("MacBridge-USB 1 PAIR\n"))
        #expect(!PipeHandshake.isPairHello("MacBridge-USB 1 \(UUID().uuidString) 00"))
        #expect(PipeHandshake.parseHello(PipeHandshake.pairHello) == nil, "a pairing hello isn't a paired hello")
        let id = UUID()
        let line = PipeHandshake.mac(agentID: id, name: "Hari’s Mac\nmini")
        let parts = line.trimmingCharacters(in: .newlines).split(separator: " ")
        #expect(parts.count == 3 && parts[0] == "MAC" && UUID(uuidString: String(parts[1])) == id, "the name can't break the line")
        #expect(PipeHandshake.offer(link: "macbridge://pair?v=1") == "OFFER macbridge://pair?v=1\n")
    }

    @Test func failedPipesBackOff() {
        #expect((0...6).map { USBBridge.retryDelay(failures: $0) } == [1, 1, 2, 2, 2, 2, 2],
                "1 s after a normal drop, then 1 and at most 2 s while dials keep failing, so unlocking reconnects quickly")
    }
}
