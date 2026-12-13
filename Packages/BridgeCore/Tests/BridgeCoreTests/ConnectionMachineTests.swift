import BridgeProtocol
import Foundation
import Testing
@testable import BridgeCore

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Retry delays are random; compare effects with the delay blanked out.
private func shape(_ effects: [ConnectionEffect]) -> [ConnectionEffect] {
    effects.map { if case .scheduleRetry = $0 { .scheduleRetry(after: -1) } else { $0 } }
}

private let retry = ConnectionEffect.scheduleRetry(after: -1)
private let close = ConnectionEffect.closeConnection(goodbye: nil)

struct Transition: Sendable, CustomTestStringConvertible {
    let from: ConnectionState
    let event: ConnectionEvent
    let to: ConnectionState
    let effects: [ConnectionEffect]
    var testDescription: String { "\(from) + \(event) → \(to)" }
}

/// Every transition in the docs 4.6 diagram, plus the lifecycle rules under it.
let transitions: [Transition] = [
    // Starting
    .init(from: .idle, event: .start(hasPairedMac: true), to: .connecting, effects: [.openConnection]),
    .init(from: .idle, event: .start(hasPairedMac: false), to: .discovering, effects: [.startDiscovery]),
    .init(from: .discovering, event: .pairedMacFound, to: .connecting, effects: [.stopDiscovery, .openConnection]),
    // Pairing
    .init(from: .discovering, event: .qrScanned, to: .claiming, effects: [.stopDiscovery, .sendPairClaim]),
    .init(from: .claiming, event: .claimAccepted(comparisonCode: "482913"), to: .awaitingApproval(comparisonCode: "482913"), effects: [.awaitPairResult]),
    .init(from: .claiming, event: .claimRefused(.pairCodeExpired), to: .discovering, effects: [.startDiscovery]),
    .init(from: .awaitingApproval(comparisonCode: "1"), event: .approved, to: .connecting, effects: [.openConnection]),
    .init(from: .awaitingApproval(comparisonCode: "1"), event: .approvalEnded, to: .discovering, effects: [.startDiscovery]),
    // Connecting and authenticating
    .init(from: .connecting, event: .transportUp(.usb), to: .authenticating, effects: []),
    .init(from: .connecting, event: .transportFailed, to: .reconnecting(attempt: 1), effects: [close, retry]),
    .init(from: .authenticating, event: .transportFailed, to: .reconnecting(attempt: 1), effects: [close, retry]),
    .init(from: .authenticating, event: .tlsEstablished, to: .negotiating, effects: [.sendHello]),
    .init(from: .authenticating, event: .agentKeyMismatch, to: .identityChanged, effects: [close, .showIdentityWarning]),
    .init(from: .connecting, event: .agentKeyMismatch, to: .identityChanged, effects: [close, .showIdentityWarning]),
    .init(from: .negotiating, event: .helloAccepted, to: .connected(.wifi), effects: [.raiseFrameLimit, .resubscribe]),
    .init(from: .negotiating, event: .deviceUnknownOrRevoked, to: .unpaired, effects: [close, .deleteCredentials]),
    .init(from: .negotiating, event: .versionUnsupported, to: .failed(.versionUnsupported), effects: [close]),
    .init(from: .negotiating, event: .connectionLost, to: .reconnecting(attempt: 1), effects: [close, retry]),
    // Connected
    .init(from: .connected(.wifi), event: .connectionLost, to: .reconnecting(attempt: 1), effects: [close, retry]),
    .init(from: .connected(.wifi), event: .goodbye(.restarting), to: .reconnecting(attempt: 1), effects: [close, retry]),
    .init(from: .connected(.wifi), event: .goodbye(.unknown("updating")), to: .reconnecting(attempt: 1), effects: [close, retry]),
    .init(from: .connected(.wifi), event: .goodbye(.sleeping), to: .macUnavailable(.sleeping), effects: [close, .startSlowProbe(every: 60)]),
    .init(from: .connected(.wifi), event: .goodbye(.userSwitched), to: .macUnavailable(.userSwitched), effects: [close, .startSlowProbe(every: 60)]),
    .init(from: .connected(.wifi), event: .goodbye(.paused), to: .macUnavailable(.paused), effects: [close, .startSlowProbe(every: 60)]),
    .init(from: .connected(.wifi), event: .goodbye(.revoked), to: .unpaired, effects: [close, .deleteCredentials]),
    .init(from: .connected(.wifi), event: .userDisconnected, to: .idle, effects: [close]),
    // App lifecycle
    .init(from: .connected(.usb), event: .backgrounded, to: .suspended, effects: [.closeConnection(goodbye: .backgrounding), .cancelRetry, .stopSlowProbe]),
    .init(from: .connecting, event: .backgrounded, to: .suspended, effects: [.closeConnection(goodbye: .backgrounding), .cancelRetry, .stopSlowProbe]),
    .init(from: .reconnecting(attempt: 3), event: .backgrounded, to: .suspended, effects: [.cancelRetry, .stopSlowProbe]),
    .init(from: .macUnavailable(.sleeping), event: .backgrounded, to: .suspended, effects: [.cancelRetry, .stopSlowProbe]),
    .init(from: .suspended, event: .foregrounded, to: .connecting, effects: [.openConnection]),
    // Waiting to retry
    .init(from: .reconnecting(attempt: 2), event: .retryDue, to: .connecting, effects: [.openConnection]),
    .init(from: .reconnecting(attempt: 2), event: .networkChanged, to: .connecting, effects: [.cancelRetry, .openConnection]),
    // Failed
    .init(from: .failed(.unreachable), event: .userRetry, to: .connecting, effects: [.stopSlowProbe, .openConnection]),
    .init(from: .failed(.unreachable), event: .macReappeared, to: .connecting, effects: [.stopSlowProbe, .openConnection]),
    .init(from: .failed(.versionUnsupported), event: .userRetry, to: .connecting, effects: [.openConnection]),
    .init(from: .failed(.unreachable), event: .chooseOtherMac, to: .discovering, effects: [.stopSlowProbe, .startDiscovery]),
    // Mac away
    .init(from: .macUnavailable(.sleeping), event: .macReappeared, to: .connecting, effects: [.stopSlowProbe, .openConnection]),
    .init(from: .macUnavailable(.userSwitched), event: .networkChanged, to: .connecting, effects: [.stopSlowProbe, .openConnection]),
    // Unpaired and identity changed
    .init(from: .unpaired, event: .credentialsDeleted, to: .discovering, effects: [.startDiscovery]),
    .init(from: .identityChanged, event: .qrScanned, to: .claiming, effects: [.sendPairClaim]),
    .init(from: .identityChanged, event: .removeMac, to: .discovering, effects: [.deleteCredentials, .startDiscovery]),
]

@Suite("ConnectionMachine")
struct ConnectionMachineTests {
    @Test func moduleIsLinked() {
        #expect(BridgeCoreModule.name == "BridgeCore")
    }

    @Test(arguments: transitions)
    func transition(_ t: Transition) {
        var machine = ConnectionMachine(state: t.from)
        let effects = machine.handle(t.event, now: 0)
        #expect(machine.state == t.to)
        #expect(shape(effects) == t.effects)
    }

    @Test(arguments: [
        (ConnectionState.idle, ConnectionEvent.helloAccepted),
        (.connected(.wifi), .approved),
        (.discovering, .retryDue),
        (.suspended, .connectionLost),
        (.unpaired, .helloAccepted),
        (.identityChanged, .helloAccepted),
        (.claiming, .tlsEstablished),
    ])
    func eventsThatDontApplyAreIgnored(_ state: ConnectionState, _ event: ConnectionEvent) {
        var machine = ConnectionMachine(state: state)
        #expect(machine.handle(event, now: 0).isEmpty)
        #expect(machine.state == state)
    }

    @Test func transportKindIsKept() {
        var m = ConnectionMachine(state: .connecting)
        m.handle(.transportUp(.usb), now: 0)
        m.handle(.tlsEstablished, now: 0)
        m.handle(.helloAccepted, now: 0)
        #expect(m.state == .connected(.usb))
    }

    /// Keeps failing from t = 0; gives up once 120 s have passed.
    @Test func failsAfterTheTwoMinuteWindow() {
        var random = SeededRandom(state: 1)
        var m = ConnectionMachine(state: .connecting)
        var now: TimeInterval = 0
        var attempts = 0
        while true {
            let effects = m.handle(.transportFailed, now: now, random: &random)
            if case .failed = m.state {
                #expect(effects.contains(.startSlowProbe(every: 60)))
                break
            }
            guard case let .scheduleRetry(after: delay)? = effects.last else { Issue.record("no retry"); return }
            #expect(delay <= m.policy.ceiling(attempt: attempts))
            attempts += 1
            now += max(delay, 1)
            m.handle(.retryDue, now: now, random: &random)
            #expect(m.state == .connecting)
        }
        #expect(m.state == .failed(.unreachable))
        #expect(now >= 120)
        #expect(attempts > 3)
    }

    @Test func aGoodbyeDoesNotCountAsFailure() {
        var m = ConnectionMachine(state: .connected(.wifi))
        m.handle(.goodbye(.restarting), now: 1000)
        #expect(m.context.failureStartedAt == nil)
        m.handle(.retryDue, now: 1001)
        m.handle(.transportFailed, now: 1010)          // the window starts here, not at the goodbye
        #expect(m.context.failureStartedAt == 1010)
        m.handle(.retryDue, now: 1011)
        m.handle(.transportFailed, now: 1129)          // 119 s into the window
        #expect(m.state != .failed(.unreachable))
        m.handle(.retryDue, now: 1130)
        m.handle(.transportFailed, now: 1131)          // 121 s
        #expect(m.state == .failed(.unreachable))
    }

    @Test func comingBackToTheForegroundResetsTheWindow() {
        var m = ConnectionMachine(state: .connecting)
        m.handle(.transportFailed, now: 0)
        m.handle(.backgrounded, now: 50)
        m.handle(.foregrounded, now: 500)
        #expect(m.context.failureStartedAt == nil)
        m.handle(.transportFailed, now: 501)
        #expect(m.state == .reconnecting(attempt: 1))
    }

    @Test func successResetsTheRetryCounter() {
        var m = ConnectionMachine(state: .connecting)
        m.handle(.transportFailed, now: 0)
        m.handle(.retryDue, now: 1)
        m.handle(.transportFailed, now: 1)
        #expect(m.context.attempt == 2)
        m.handle(.retryDue, now: 2)
        m.handle(.transportUp(.wifi), now: 2)
        m.handle(.tlsEstablished, now: 2)
        m.handle(.helloAccepted, now: 2)
        #expect(m.context.attempt == 0)
        #expect(m.context.failureStartedAt == nil)
    }
}

@Suite("BackoffPolicy")
struct BackoffPolicyTests {
    @Test func ceilingDoublesToTheCap() {
        let p = BackoffPolicy.standard
        #expect((0..<9).map { p.ceiling(attempt: $0) } == [0.5, 1, 2, 4, 8, 16, 30, 30, 30])
        #expect(p.ceiling(attempt: 10_000) == 30)
    }

    @Test func fullJitterStaysWithinBounds() {
        var random = SeededRandom(state: 42)
        let p = BackoffPolicy.standard
        for attempt in 0..<8 {
            let samples = (0..<2000).map { _ in p.delay(attempt: attempt, random: &random) }
            let ceiling = p.ceiling(attempt: attempt)
            #expect(samples.allSatisfy { $0 >= 0 && $0 <= ceiling })
            let mean = samples.reduce(0, +) / Double(samples.count)
            #expect(abs(mean - ceiling / 2) < ceiling * 0.05, "mean \(mean) for ceiling \(ceiling)")
        }
    }
}

@Suite("Redactor (diagnostics)")
struct RedactorTests {
    @Test func pairingLinksGo() {
        #expect(Redactor.redact("scan macbridge://pair?v=1&c=ABCDEF&h=192.168.1.5 now") == "scan [pairing link] now")
    }

    @Test func addressesKeepTheirLastPart() {
        #expect(Redactor.redact("from 192.168.1.42:47800") == "from x.x.x.42:47800")
        #expect(Redactor.redact("fe80::10e0:74fc:5103:1fd2%en0 up") == "x::1fd2%en0 up")
        #expect(Redactor.redact("router 02:00:00:00:00:01") == "router x::01")
        #expect(Redactor.redact("at 10:00:01.123") == "at 10:00:01.123", "times stay")
    }

    @Test func pinsAndFingerprintsAreShortened() {
        let pin = "lckcGyJhK-V0pDWHfGRqaQijwrx2Cpc8w7TatTZXIEM"
        #expect(Redactor.redact("pin \(pin).") == "pin lckcGy….")
        let hex = "a52e1db894f0b6a91c095978bb65d4a13d25897f1ab8d563be9d2960d20b6f59"
        #expect(Redactor.redact(hex) == "a52e1db8…")
    }

    @Test func ordinaryTextStays() {
        let text = "Connected · Wi-Fi, 3 devices, version 0.1.0, port 47800"
        #expect(Redactor.redact(text) == text)
    }
}
