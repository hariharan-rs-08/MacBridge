import Testing
@testable import BridgeSecurity

@Suite("AddressPolicy.acceptsInbound (6.11)")
struct AddressPolicyInboundTests {
    @Test(arguments: ["127.0.0.1", "127.5.0.1", "::1", "192.168.1.5", "::ffff:192.168.1.5", "::FFFF:10.0.0.2",
                      "fe80::1%en0", "fd12::1", "100.100.1.1"])
    func accepted(_ address: String) { #expect(AddressPolicy.acceptsInbound(address)) }

    @Test(arguments: ["8.8.8.8", "::ffff:8.8.8.8", "2001:db8::1", "192.168.001.1", "localhost", "", "::ffff:"])
    func refused(_ address: String) { #expect(!AddressPolicy.acceptsInbound(address)) }
}
