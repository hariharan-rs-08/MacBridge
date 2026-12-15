import AgentServer
import AgentUSB
import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import Foundation
import Network
import Testing
@testable import CompanionSession

/// Phase 7 without a cable: the agent's USB bridge dials the iPhone's USB
/// link over loopback instead of through usbmuxd; everything else (pipe
/// handshake, splice, mutual TLS, session) is the real code (docs 7.4).
@Suite("USB end to end", .serialized)
struct USBFlowTests {
    func setUp() async throws -> (TestAgent, PairedMac, USBLink, UInt16, USBBridge) {
        let agent = try await TestAgent.start()
        let loopback = try await agent.server.startLoopback()
        let mac = try await Companion.pair(with: agent)
        let link = USBLink { USBLink.Pairing(agentID: mac.agentID, deviceID: mac.deviceID, key: mac.usbLinkKey) }
        let linkPort = try #require(await link.start(port: 0))
        let registry = agent.registry
        let bridge = USBBridge(keys: { id in
            guard let record = await registry.device(id: id), !record.revoked else { return nil }
            return record.usbLinkKey
        }, bridgePort: { loopback }, dial: { _ in
            let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: linkPort)!, using: .tcp)
            connection.start(queue: DispatchQueue(label: "test.usb.dial"))
            return connection
        })
        return (agent, mac, link, linkPort, bridge)
    }

    @Test func aSessionRunsOverTheUSBPipe() async throws {
        let (agent, mac, link, _, bridge) = try await setUp()
        await bridge.attached(1)
        #expect(await eventually { await link.hasPipe }, "the pipe authenticated with usbLinkKey")
        let session = CompanionSession(mac: mac, identity: TestIdentities.load(.device).identity, hello: Companion.hello(),
                                       policy: Companion.fastPolicy, settings: Companion.fastSettings, usb: link)
        await session.start()
        #expect(await eventually { await session.state == .connected(.usb) }, "mutual TLS end to end through the splice")
        let list = try await session.request(.capabilitiesList, Empty(), as: CapabilityList.self)
        #expect(!list.capabilities.isEmpty)
        await session.disconnect()
        await bridge.detached(1)
        await link.stop()
        await agent.server.stop()
    }

    @Test func aRevokedDeviceGetsNoPipe() async throws {
        let (agent, mac, link, _, bridge) = try await setUp()
        await agent.server.revoke(mac.deviceID)
        await bridge.attached(1)
        try await Task.sleep(for: .seconds(1))
        #expect(await link.hasPipe == false)
        await bridge.detached(1)
        await link.stop()
        await agent.server.stop()
    }

    @Test func aWrongKeyIsRefusedByTheIPhone() async throws {
        let (agent, mac, _, _, _) = try await setUp()
        // An attacker on the Mac without the pairing's key.
        let link = USBLink { USBLink.Pairing(agentID: mac.agentID, deviceID: mac.deviceID, key: mac.usbLinkKey) }
        let port = try #require(await link.start(port: 0))
        let impostor = USBBridge(keys: { _ in Data(repeating: 1, count: 32) }, bridgePort: { await agent.server.loopbackPort }, dial: { _ in
            let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            connection.start(queue: DispatchQueue(label: "test.usb.impostor"))
            return connection
        })
        await impostor.attached(1)
        try await Task.sleep(for: .seconds(1))
        #expect(await link.hasPipe == false)
        await impostor.detached(1)
        await link.stop()
        await agent.server.stop()
    }

    /// docs 7.4, USB pairing: no QR code; the link comes through the cable,
    /// the claim runs through the splice, and the Mac user still approves.
    @Test func anUnpairedIPhonePairsOverTheCable() async throws {
        let agent = try await TestAgent.start()
        let loopback = try await agent.server.startLoopback()
        let link = USBLink { nil }
        let linkPort = try #require(await link.start(port: 0))
        let pairing = USBBridge.Pairing(identify: { (agent.agentID, "Test Mac") }, offer: {
            let code = await agent.server.pairing.open()
            return PairingPayload(macName: "Test Mac", agentID: agent.agentID, agentPin: agent.server.pin,
                                  hosts: [], port: agent.port, code: code).usbOfferLink
        })
        let bridge = USBBridge(keys: { _ in nil }, bridgePort: { loopback }, pairing: pairing, dial: { _ in
            let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: linkPort)!, using: .tcp)
            connection.start(queue: DispatchQueue(label: "test.usb.pair"))
            return connection
        })
        await bridge.attached(1)
        #expect(await eventually { await link.pairingOfferCount > 0 }, "the Mac on the cable offered pairing")
        let (payload, splice) = try #require(await link.requestPairing())
        #expect(payload.agentID == agent.agentID && payload.hosts.isEmpty)
        let mac = try await PairingClient.pair(payload: payload, over: splice, identity: TestIdentities.load(.device).identity,
                                               device: Companion.device) { _ in }
        #expect(mac.agentID == agent.agentID && mac.usbLinkKey.count == 32)
        #expect(agent.desk.seen.count == 1, "the Mac user approved it, as with a QR code")
        await bridge.detached(1)
        await link.stop()
        await agent.server.stop()
    }

    @Test func untrustedNetworksStillServeUSB() async throws {
        let agent = try await TestAgent.start()
        #expect(try await agent.server.startLoopback() > 0)
        #expect(agent.server.loopbackPort != nil)
        await agent.server.stop()
    }
}
