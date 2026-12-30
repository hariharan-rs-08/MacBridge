import BridgeProtocol
import Foundation
import Testing
@testable import AgentCapabilities

/// Mac Lock without locking anything: wording, state and rules.
@Suite("Mac Lock")
struct MacLockTests {
    static func status(locked: Bool = false, since: Date? = nil, displayOn: Bool = true, keepers: [SleepKeeper] = [],
                       kept: Bool = false, until: Date? = nil) -> MacPower.Status {
        MacPower.Status(locked: locked, lockedSince: since, displayOn: displayOn, keepers: keepers, keptAwake: kept, keptAwakeUntil: until)
    }

    @Test func stateFollowsTheLock() {
        let open = MacLockHandler.items(Self.status(), now: Date())
        #expect(open["system.lock"] == .text("unlocked") && open["system.lockDetail"] == .text("") && open["system.display"] == .text("on"))
        let locked = MacLockHandler.items(Self.status(locked: true, displayOn: false), now: Date())
        #expect(locked["system.lock"] == .text("locked") && locked["system.lockDetail"] == .text("Unlock at the Mac"))
        #expect(locked["system.display"] == .text("off"))
    }

    @Test func whatKeepsTheMacAwake() {
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        #expect(MacLockHandler.awakeText(Self.status(), time: time) == "Can sleep when idle")
        let music = SleepKeeper(name: "Music", kind: .system)
        #expect(MacLockHandler.awakeText(Self.status(keepers: [music]), time: time) == "Kept awake by Music")
        #expect(MacLockHandler.awakeText(Self.status(keepers: [music], kept: true), time: time) == "Kept awake until turned off")
    }

    @Test func assertionsThatDoNotCount() {
        #expect(SleepKeeper.Kind(types: ["UserIsActive"]) == nil)
        #expect(SleepKeeper.Kind(types: ["PreventUserIdleSystemSleep"]) == .system)
        #expect(SleepKeeper.Kind(types: ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep"]) == .display)
        #expect(SleepKeeper.displayName(process: "powerd", appName: nil) == nil)
        #expect(SleepKeeper.displayName(process: "caffeinate", appName: nil) == "caffeinate")
    }

    @Test func keepAwakeDuration() {
        #expect(KeepAwakeRequest(on: true, duration: "60").minutes == 60)
        #expect(KeepAwakeRequest(on: true, duration: "0").minutes == nil && KeepAwakeRequest(on: true).minutes == nil)
        #expect(KeepAwakeRequest(on: true, duration: "99999").minutes == 24 * 60)
    }

    @Test func everyOperationNeedsItsPermission() {
        let policies = MacLockHandler().policies
        #expect(policies.count == 3 && policies.allSatisfy { $0.permission == .systemPower && $0.kind == .command })
        #expect(policies.first { $0.op == .systemLock }?.apiTier == .undocumented)
    }
}
