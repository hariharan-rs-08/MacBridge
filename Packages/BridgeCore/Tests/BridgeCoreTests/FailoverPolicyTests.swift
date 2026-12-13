import Foundation
import Testing
@testable import BridgeCore

private let studio = UUID(uuidString: "A0000000-0000-4000-8000-000000000001")!
private let laptop = UUID(uuidString: "B0000000-0000-4000-8000-000000000002")!

/// Ticks once a second from `start` to `end`, returning when each action happened.
private func run(_ policy: inout FailoverPolicy, from start: Int, to end: Int) -> [(Int, FailoverPolicy.Action)] {
    var log: [(Int, FailoverPolicy.Action)] = []
    for second in start...end {
        for action in policy.tick(at: TimeInterval(second)) { log.append((second, action)) }
    }
    return log
}

@Suite("FailoverPolicy (docs 7.7)")
struct FailoverPolicyTests {
    @Test func noProbingBefore30SecondsOfSilence() {
        var p = FailoverPolicy(preferred: studio, now: 0)
        #expect(run(&p, from: 0, to: 29).isEmpty)
    }

    @Test func probesBackOff4_8_16_32_thenEvery60() {
        var p = FailoverPolicy(preferred: studio, now: 0)
        let times = run(&p, from: 0, to: 220).filter { $0.1 == .probeOthers }.map(\.0)
        #expect(times == [30, 34, 42, 58, 90, 150, 210])
    }

    @Test func anAnswerFromTheActiveMacResetsEverything() {
        var p = FailoverPolicy(preferred: studio, now: 0)
        _ = run(&p, from: 0, to: 40)                   // probing has started
        #expect(p.heard(from: studio, at: 41).isEmpty)
        #expect(run(&p, from: 42, to: 70).isEmpty)     // silent again only from 71
        #expect(run(&p, from: 71, to: 71).map(\.1) == [.probeOthers])
    }

    @Test func switchesToAnotherMacThenBackToThePreferredOne() {
        var p = FailoverPolicy(preferred: studio, now: 0)
        #expect(run(&p, from: 0, to: 30).map(\.1) == [.probeOthers])
        #expect(p.heard(from: laptop, at: 31) == [.switchTo(laptop)])
        #expect(p.active == laptop)

        // The preferred Mac is probed every 15 s while the laptop is showing.
        let preferredProbes = run(&p, from: 32, to: 76).filter { $0.1 == .probePreferred }.map(\.0)
        #expect(preferredProbes == [46, 61, 76])

        #expect(p.heard(from: studio, at: 77) == [.switchTo(studio)])
        #expect(p.active == studio)
        #expect(run(&p, from: 78, to: 100).isEmpty)
    }

    @Test func anotherMacIsIgnoredWhileTheActiveOneIsHealthy() {
        var p = FailoverPolicy(preferred: studio, now: 0)
        #expect(p.heard(from: laptop, at: 10).isEmpty)
        #expect(p.active == studio)
    }

    @Test func foregroundResetsTheSilenceWindow() {
        var p = FailoverPolicy(preferred: studio, now: 0)
        _ = run(&p, from: 0, to: 25)
        p.foregrounded(at: 25)
        #expect(run(&p, from: 26, to: 54).isEmpty)
        #expect(run(&p, from: 55, to: 55).map(\.1) == [.probeOthers])
    }

    @Test func foregroundChecksThePreferredMacAtOnce() {
        var p = FailoverPolicy(preferred: studio, now: 0)
        _ = run(&p, from: 0, to: 30)
        _ = p.heard(from: laptop, at: 31)
        p.foregrounded(at: 35)
        #expect(run(&p, from: 35, to: 35).map(\.1) == [.probePreferred])
    }

    @Test func userSelectionBecomesPreferredAndActive() {
        var p = FailoverPolicy(preferred: studio, now: 0)
        p.userSelected(laptop, at: 5)
        #expect(p.preferred == laptop && p.active == laptop)
        #expect(run(&p, from: 6, to: 34).isEmpty)
    }
}
