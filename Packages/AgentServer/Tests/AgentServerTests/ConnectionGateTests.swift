import BridgeTestSupport
import Testing
@testable import AgentServer

@Suite("ConnectionGate (6.11)")
struct ConnectionGateTests {
    @Test func perAddressAndTotalLimits() async {
        var limits = ConnectionLimits()
        limits.perAddress = 2
        limits.total = 3
        let gate = ConnectionGate(limits: limits, clock: ManualClock(now: 0))
        #expect(await gate.admit("10.0.0.1"))
        #expect(await gate.admit("10.0.0.1"))
        #expect(await gate.admit("10.0.0.1") == false, "per-address limit")
        #expect(await gate.admit("10.0.0.2"))
        #expect(await gate.admit("10.0.0.3") == false, "total limit")
        await gate.release("10.0.0.1")
        #expect(await gate.admit("10.0.0.3"))
        await gate.release("10.0.0.9")   // unknown: ignored
        #expect(await gate.unauthenticatedCount == 3)
    }

    @Test func claimsPerMinuteSlide() async {
        let clock = ManualClock(now: 1000)
        let gate = ConnectionGate(limits: ConnectionLimits(), clock: clock)
        for _ in 0..<5 { #expect(await gate.allowClaim(from: "10.0.0.1")) }
        #expect(await gate.allowClaim(from: "10.0.0.1") == false)
        #expect(await gate.allowClaim(from: "10.0.0.2"), "other addresses unaffected")
        clock.advance(by: 61)
        #expect(await gate.allowClaim(from: "10.0.0.1"))
    }
}

@Suite("LocalAddresses")
struct LocalAddressesTests {
    @Test func keepsAllowedIPv4First() {
        let entries = [
            LocalAddresses.Entry(interface: "en0", address: "fe80::1%en0"),
            LocalAddresses.Entry(interface: "en0", address: "192.168.1.5"),
            LocalAddresses.Entry(interface: "en1", address: "8.8.8.8"),
            LocalAddresses.Entry(interface: "utun3", address: "100.101.102.103"),
            LocalAddresses.Entry(interface: "en0", address: "192.168.1.5"),
            LocalAddresses.Entry(interface: "awdl0", address: "fe80::2%awdl0"),
            LocalAddresses.Entry(interface: "llw0", address: "fe80::2%llw0"),
            LocalAddresses.Entry(interface: "utun1", address: "fe80::3%utun1"),
        ]
        #expect(LocalAddresses.select(entries).map(\.address) == ["192.168.1.5", "100.101.102.103", "fe80::1%en0"])
    }

    @Test func readsThisMac() {
        #expect(LocalAddresses.current().allSatisfy { !$0.address.hasPrefix("127.") })
    }
}
