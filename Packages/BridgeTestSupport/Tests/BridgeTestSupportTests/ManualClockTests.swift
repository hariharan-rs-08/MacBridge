import Foundation
import Testing
@testable import BridgeTestSupport

@Suite("ManualClock")
struct ManualClockTests {
    @Test func sleepWaitsForAdvance() async throws {
        let clock = ManualClock(now: 100)
        let task = Task { try await clock.sleep(for: 5); return clock.now }
        while clock.sleeperCount == 0 { await Task.yield() }
        clock.advance(by: 4)
        #expect(clock.sleeperCount == 1)          // not due yet
        clock.advance(by: 1)
        #expect(try await task.value == 105)
    }

    @Test func zeroSleepReturnsAtOnce() async throws {
        let clock = ManualClock()
        try await clock.sleep(for: 0)
        #expect(clock.now == 0)
    }
}
