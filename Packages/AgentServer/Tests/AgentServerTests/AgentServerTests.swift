import Testing
@testable import AgentServer

@Test func moduleIsLinked() {
    #expect(AgentServerModule.name == "AgentServer")
}
