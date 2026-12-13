import BridgeProtocol
import BridgeSecurity
import BridgeTestSupport
import Foundation
import Testing
@testable import AgentServer

final class ApprovalLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [PendingApproval] = []
    func add(_ approval: PendingApproval) { lock.withLock { items.append(approval) } }
    var all: [PendingApproval] { lock.withLock { items } }
}

struct Fixture {
    let clock = ManualClock(now: 1000)
    let registry = InMemoryDeviceRegistry()
    let approvals = ApprovalLog()
    let agent = TestIdentities.load(.agent)
    let device = TestIdentities.load(.device)
    let coordinator: PairingCoordinator

    init() {
        let approvals = self.approvals
        coordinator = PairingCoordinator(agentID: UUID(), agentPin: agent.pin, registry: registry, clock: clock) {
            approvals.add($0)
        }
    }

    func claim(_ code: String) -> PairClaim {
        PairClaim(code: code, deviceName: "Test iPhone", platform: "iOS", model: "iPhone18,2")
    }
}

private func failure(_ body: () async throws -> Void) async -> PairingFailure? {
    do { try await body(); return nil } catch let error as PairingFailure { return error } catch { return nil }
}

/// Lets the coordinator's timeout task reach its sleep before time moves.
private func settle(_ clock: ManualClock, sleepers: Int = 1) async {
    for _ in 0..<1000 where clock.sleeperCount < sleepers { await Task.yield() }
}

@Suite("PairingCoordinator (ADR-013)")
struct PairingCoordinatorTests {
    @Test func moduleIsLinked() {
        #expect(AgentServerModule.name == "AgentServer")
    }

    @Test func rightCodeGivesTheComparisonCode() async throws {
        let f = Fixture()
        let code = await f.coordinator.open()
        let approval = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin)
        #expect(approval.comparisonCode == ComparisonCode.compute(code: code, agent: f.agent.pin, device: f.device.pin))
        #expect(approval.deviceName == "Test iPhone")
        #expect(f.approvals.all.map(\.id) == [approval.id])
    }

    @Test func noClaimWithoutAWindow() async {
        let f = Fixture()
        let e = await failure { _ = try await f.coordinator.claim(f.claim(PairingCode.random().text), devicePin: f.device.pin) }
        #expect(e == .noWindow)
    }

    @Test func codeIsSingleUse() async throws {
        let f = Fixture()
        let code = await f.coordinator.open()
        _ = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin)
        let e = await failure { _ = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin) }
        #expect(e == .noWindow)
    }

    @Test func expiresAfterFiveMinutes() async {
        let f = Fixture()
        let code = await f.coordinator.open()
        f.clock.advance(by: 301)
        let e = await failure { _ = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin) }
        #expect(e == .codeExpired)
        #expect(await f.coordinator.isOpen == false)
    }

    @Test func tenWrongCodesCloseTheWindow() async {
        let f = Fixture()
        let code = await f.coordinator.open()
        for attempt in 1...10 {
            let e = await failure { _ = try await f.coordinator.claim(f.claim(PairingCode.random().text), devicePin: f.device.pin) }
            #expect(e == (attempt < 10 ? .codeInvalid : .tooManyAttempts))
        }
        let e = await failure { _ = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin) }
        #expect(e == .noWindow)   // even the right code is refused now
    }

    @Test func malformedCodeCountsAsWrong() async {
        let f = Fixture()
        _ = await f.coordinator.open()
        let e = await failure { _ = try await f.coordinator.claim(f.claim("not a code"), devicePin: f.device.pin) }
        #expect(e == .codeInvalid)
    }

    @Test func openingAgainReplacesTheCode() async {
        let f = Fixture()
        let first = await f.coordinator.open()
        _ = await f.coordinator.open()
        let e = await failure { _ = try await f.coordinator.claim(f.claim(first.text), devicePin: f.device.pin) }
        #expect(e == .codeInvalid)
    }

    @Test func approvalCreatesTheDeviceAndAnswersAWaitingResult() async throws {
        let f = Fixture()
        let code = await f.coordinator.open()
        let approval = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin)
        let waiting = Task { try await f.coordinator.result(for: f.device.pin) }
        await Task.yield()
        #expect(await f.coordinator.approve(approval.id))
        let result = try await waiting.value
        let record = try #require(await f.registry.device(withPin: f.device.pin))
        #expect(result.deviceID == record.id)
        #expect(result.grants == ["system.metrics.read"])
        #expect(result.usbLinkKey.count == 32)
        #expect(await f.coordinator.approve(approval.id) == false)    // decided once
    }

    @Test func resultAfterApprovalIsKept() async throws {
        let f = Fixture()
        let code = await f.coordinator.open()
        let approval = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin)
        await f.coordinator.approve(approval.id)
        #expect(try await f.coordinator.result(for: f.device.pin).agentID == f.coordinator.agentID)
    }

    @Test func rejection() async throws {
        let f = Fixture()
        let code = await f.coordinator.open()
        let approval = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin)
        #expect(await f.coordinator.reject(approval.id))
        let e = await failure { _ = try await f.coordinator.result(for: f.device.pin) }
        #expect(e == .rejected)
        #expect(await f.registry.all().isEmpty)
    }

    @Test func approvalTimesOutAfterTwoMinutes() async throws {
        let f = Fixture()
        let code = await f.coordinator.open()
        _ = try await f.coordinator.claim(f.claim(code.text), devicePin: f.device.pin)
        await settle(f.clock)
        let waiting = Task { await failure { _ = try await f.coordinator.result(for: f.device.pin) } }
        await Task.yield()
        f.clock.advance(by: 121)
        #expect(await waiting.value == .timedOut)
    }

    @Test func resultWithoutClaim() async {
        let f = Fixture()
        let e = await failure { _ = try await f.coordinator.result(for: f.device.pin) }
        #expect(e == .noClaim)
    }

    @Test func deviceNamesAreCleaned() async throws {
        let f = Fixture()
        let code = await f.coordinator.open()
        let claim = PairClaim(code: code.text, deviceName: "\u{7}Evil\n" + String(repeating: "x", count: 100), platform: "", model: "M")
        let approval = try await f.coordinator.claim(claim, devicePin: f.device.pin)
        #expect(approval.deviceName.count == 64 && !approval.deviceName.contains("\n"))
        #expect(approval.platform == "?")
    }
}
