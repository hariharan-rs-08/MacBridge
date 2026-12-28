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

/// Level 7: the Mac's role and progress text win over the guesses, which
/// only older Mac apps need.
@MainActor
@Test func theMacSaysWhatAButtonMeans() {
    let quit = ButtonNode(label: "Beenden", action: ActionRef(op: "apps.close"), role: .destructive, progressLabel: "Wird beendet…")
    #expect(ButtonView.isDestructive(quit) && ButtonView.progressText(quit) == "Wird beendet…")
    #expect(!ButtonView.isDestructive(ButtonNode(label: "Stop", action: ActionRef(op: "timer.stop"), role: .standard)))
    let old = ButtonNode(label: "Quit", action: ActionRef(op: "processes.quit"))
    #expect(ButtonView.isDestructive(old) && ButtonView.progressText(old) == "Quitting…")
}
