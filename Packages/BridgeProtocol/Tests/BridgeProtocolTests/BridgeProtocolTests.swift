import Testing
@testable import BridgeProtocol

@Test func moduleIsLinked() {
    #expect(BridgeProtocolModule.name == "BridgeProtocol")
}
