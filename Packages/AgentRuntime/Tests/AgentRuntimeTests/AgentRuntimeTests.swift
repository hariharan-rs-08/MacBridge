import BridgeProtocol
import Testing
@testable import AgentRuntime

@Test func moduleIsLinked() { #expect(AgentRuntimeModule.name == "AgentRuntime") }

@Test func staticEnvironmentFollowsEvents() async {
    let environment = StaticSessionEnvironment()
    environment.send(.screenLocked)
    #expect(await environment.isScreenLocked)
    environment.send(.userSwitchedOut)
    #expect(await environment.isActiveConsoleUser == false)
    environment.send(.screenUnlocked)
    #expect(await environment.isScreenLocked == false)
}

@Test func auditSinkKeepsEntries() async {
    let sink = InMemoryAuditSink()
    await sink.record(AuditEntry(time: .now, principal: "local", op: "apps.launch", outcome: "ok"))
    #expect(await sink.entries.count == 1)
}
