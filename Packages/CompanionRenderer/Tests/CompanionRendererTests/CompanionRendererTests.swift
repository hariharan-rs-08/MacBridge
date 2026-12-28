import BridgeProtocol
import Testing
@testable import CompanionRenderer

@Test func rendererLevelMatchesTheProtocol() {
    #expect(CompanionRendererModule.rendererLevel == ProtocolVersion.rendererLevel)
    #expect(UINode.supportedTypes.isSuperset(of: UINode.level1Types) && UINode.supportedTypes.contains("artwork"))
}

@Test func parametersAreResolved() {
    let action = ActionRef(op: "processes.quit", params: ["pid": .string("$item.pid"), "value": .controlValue, "fixed": .number(1)])
    let row = Row(["pid": .number(42), "name": .string("Safari")])
    let params = action.resolvedParams(controlValue: .bool(true), row: row)
    #expect(params["pid"] == .number(42))
    #expect(params["value"] == .bool(true))
    #expect(params["fixed"] == .number(1))
}

@Test func missingRowFieldKeepsThePlaceholder() {
    let action = ActionRef(op: "x", params: ["p": .string("$item.missing")])
    #expect(action.resolvedParams(controlValue: nil, row: Row([:]))["p"] == .string("$item.missing"))
}

@Test func formatting() {
    #expect(Formatting.level(95, [Threshold(atLeast: 70, level: .warning), Threshold(atLeast: 90, level: .critical)]) == .critical)
    #expect(Formatting.level(10, nil) == .normal)
    #expect(Formatting.string(0, .bytes).contains("0"))
}
