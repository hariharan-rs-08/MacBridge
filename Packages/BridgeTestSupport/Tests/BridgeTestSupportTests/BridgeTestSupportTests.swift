import Testing
@testable import BridgeTestSupport

@Test func moduleIsLinked() {
    #expect(BridgeTestSupportModule.name == "BridgeTestSupport")
}
