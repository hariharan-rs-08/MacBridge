import Testing
@testable import CompanionRenderer

@Test func moduleIsLinked() {
    #expect(CompanionRendererModule.name == "CompanionRenderer")
}
