import BridgeProtocol
import CompanionRenderer
import CompanionSession
import Foundation
import Testing
@testable import CompanionHost

@Suite("Action wording")
struct ActionWordingTests {
    let xcode = Row(["id": .string("com.apple.dt.Xcode"), "label": .string("Xcode")])

    @Test func quittingNamesTheAppAndTheMac() {
        let copy = ActionWording.confirmation(ActionRef(op: "processes.quit"), xcode, macName: "Studio Mac")
        #expect(copy.title == "Quit “Xcode” on Studio Mac?" && copy.button == "Quit Xcode")
        #expect(ActionWording.confirmation(ActionRef(op: "x.new"), nil, macName: nil).title == "Do this on the Mac?")
    }

    @Test func failuresCarryTheMacsReason() {
        let quit = ActionRef(op: "processes.quit")
        #expect(ActionWording.failure(quit, xcode, macMessage: "it has unsaved changes", macName: "Studio Mac") == "Couldn’t quit Xcode. It has unsaved changes.")
        let own = ActionRef(op: "apps.hide", failureText: "Couldn’t hide {label}.")
        #expect(ActionWording.failure(own, xcode, macMessage: "no", macName: nil) == "Couldn’t hide Xcode. No.")
        #expect(ActionWording.failure(own, nil, macMessage: "no", macName: nil) == "That didn’t work. No.", "no {label} is ever shown")
        #expect(ActionWording.failure(quit, nil, macMessage: nil, macName: "Studio Mac") == "Couldn’t quit the app. Studio Mac didn’t answer.")
    }

    /// Design V5, V6 and X5.
    @Test func serversAndInputDevices() {
        let app = Row(["label": .string("my-app"), "ports": .string(":5173, :24678"), "canRestart": .bool(true)])
        let stop = ActionWording.confirmation(ActionRef(op: "servers.stop"), app, macName: "Studio Mac")
        #expect(stop.title == "Stop my-app?" && stop.button == "Stop my-app")
        #expect(stop.body == "This stops the server on port 5173 and the command that started it.")
        let postgres = Row(["label": .string("postgres"), "canRestart": .bool(false), "type": .string("Database")])
        #expect(ActionWording.confirmation(ActionRef(op: "servers.stop"), postgres, macName: nil).body
                == "Apps that use this database lose their connection. It can’t be started again from here.")
        let restart = ActionWording.confirmation(ActionRef(op: "servers.restart"), app, macName: "Studio Mac")
        #expect(restart.button == "Restart my-app" && !ActionWording.isDestructive("servers.restart"))
        let keyboard = Row(["label": .string("Magic Keyboard"), "symbol": .string("keyboard")])
        let disconnect = ActionWording.confirmation(ActionRef(op: "bluetooth.disconnectInput"), keyboard, macName: "Studio Mac")
        #expect(disconnect.title == "Disconnect Magic Keyboard?")
        #expect(disconnect.body == "Studio Mac may be left without a keyboard until this one connects again.")
    }
}

@Suite("ActionRunner")
@MainActor
struct ActionRunnerTests {
    let mute = ActionRef(op: "audio.setMute", params: ["muted": .controlValue])

    @Test func fastRepeatsSendOnlyTheNewest() async {
        let session = FakeWidgetSession(holdsCalls: true), runner = ActionRunner(states: StateStore())
        runner.connected(to: session, capabilities: [capability("audio.setMute")])
        for _ in 0..<4 { runner.perform(mute, controlValue: .bool(true), row: nil) }
        #expect(await eventually { await session.calls.count == 1 })
        await session.answer()
        #expect(await eventually { await session.calls.count == 2 })
        await session.answer()
        #expect(await eventually { !runner.isPending("audio.setMute") })
        #expect(await session.calls.count == 2)
    }

    @Test func confirmationComesFirstAndCanBeCancelled() async {
        let session = FakeWidgetSession(), runner = ActionRunner(states: StateStore())
        runner.connected(to: session, capabilities: [capability("processes.quit", confirms: true)])
        runner.perform(ActionRef(op: "processes.quit"), controlValue: nil, row: nil)
        runner.cancelConfirmation()
        #expect(await session.calls.isEmpty)
        runner.perform(ActionRef(op: "processes.quit"), controlValue: nil, row: nil)
        runner.confirm()
        #expect(await eventually { await session.calls == ["processes.quit"] })
    }

    @Test func aFailureShowsUntilTheNextAction() async {
        let session = FakeWidgetSession(holdsCalls: true), runner = ActionRunner(states: StateStore())
        runner.connected(to: session, capabilities: [capability("audio.setMute")])
        runner.perform(mute, controlValue: .bool(true), row: nil)
        #expect(await eventually { await session.calls.count == 1 })
        await session.answer(.timedOut)
        #expect(await eventually { runner.lastError != nil && runner.actionState("audio.setMute", rowID: nil) == .failed })
        runner.perform(mute, controlValue: .bool(true), row: nil)
        #expect(runner.lastError == nil)
    }
}
