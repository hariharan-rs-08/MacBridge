import Testing
@testable import AgentRuntime

@Test func moduleIsLinked() {
    #expect(AgentRuntimeModule.name == "AgentRuntime")
}
