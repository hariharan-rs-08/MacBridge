import BridgeProtocol
import CompanionRenderer
import Foundation
import Observation
import Testing
@testable import CompanionHost

/// Counts how often something read inside `read` changes.
@MainActor
private final class Watch {
    private(set) var changes = 0
    private let read: @MainActor () -> Void

    init(_ read: @escaping @MainActor () -> Void) {
        self.read = read
        track()
    }

    private func track() {
        withObservationTracking(read) { [weak self] in
            MainActor.assumeIsolated { self?.changes += 1 }
        }
    }

    /// Observes again (one change is reported per tracking).
    func again() { track() }
}

@Suite("Widget values are observed one by one")
@MainActor
struct ObservedStoreTests {
    @Test func aMetricOnlyRedrawsItsReaders() {
        let widgets = LiveWidgets()
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        func send(cpu: Double, at seconds: TimeInterval) {
            widgets.apply(MetricsSnapshot(capturedAt: time.addingTimeInterval(seconds), values: [
                MetricValue(id: "cpu.total", value: .percent(cpu), source: "test"),
                MetricValue(id: "disk.used", value: .bytes(5), source: "test"),
            ], sampledAt: ["cpu": time.addingTimeInterval(seconds), "disk": time]))
        }
        send(cpu: 1, at: 0)
        let cpu = Watch { _ = widgets.sample(for: "cpu.total") }
        let disk = Watch { _ = widgets.sample(for: "disk.used") }
        send(cpu: 2, at: 2)
        #expect(cpu.changes == 1 && disk.changes == 0)
    }

    @Test func aStatePathOnlyRedrawsItsReaders() {
        let widgets = LiveWidgets()
        widgets.applyState(StateSnapshot(values: ["audio.volume": .number(1), "media.title": .text("A")]))
        let volume = Watch { _ = widgets.state(for: "audio.volume") }
        let title = Watch { _ = widgets.state(for: "media.title") }
        widgets.applyState(StateSnapshot(values: ["audio.volume": .number(2), "media.title": .text("A")]))
        #expect(volume.changes == 1 && title.changes == 0)
    }

    @Test func aValueThatArrivesLaterIsDrawn() {
        let store = StateStore()
        let watch = Watch { _ = store["apps.running"] }
        store.replace(with: ["apps.running": .rows([])])
        #expect(watch.changes == 1)
        watch.again()
        store.replace(with: [:])
        #expect(watch.changes == 2 && store["apps.running"] == nil, "a path the Mac no longer sends goes")
    }

    @Test func expectationsShowUntilTheMacAgreesOrItIsDropped() {
        let store = StateStore()
        store.replace(with: ["media.playing": .bool(true)])
        _ = store.expect(["media.playing": .bool(false)])
        #expect(store["media.playing"] == .bool(false))
        store.replace(with: ["media.playing": .bool(true)])       // read before the player switched
        #expect(store["media.playing"] == .bool(false))
        store.replace(with: ["media.playing": .bool(false)])
        store.replace(with: ["media.playing": .bool(true)])       // played again on the Mac
        #expect(store["media.playing"] == .bool(true))

        let second = store.expect(["media.playing": .bool(false)])
        store.drop(second)
        #expect(store["media.playing"] == .bool(true))
    }

    @Test func theStaleFlagTurnsOnByItselfAndOffWithNewValues() async {
        let widgets = LiveWidgets()
        // No group is subscribed here: stale after 6 s. These are 5.8 s old.
        widgets.apply(MetricsSnapshot(capturedAt: Date(timeIntervalSinceNow: -5.8), values: []))
        #expect(!widgets.valuesAreStale)
        #expect(await eventually { widgets.valuesAreStale })
        widgets.apply(MetricsSnapshot(capturedAt: Date(), values: []))
        #expect(!widgets.valuesAreStale)
    }
}
