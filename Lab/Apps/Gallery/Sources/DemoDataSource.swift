import Foundation
import Observation
import LabRenderer
import LabRendererUI

/// Fake metrics and state, changing every second, standing in for the agent's
/// metrics.subscribe and state.subscribe streams. Actions are logged and
/// applied to the state the way the agent would.
@MainActor
@Observable
final class DemoDataSource: WidgetDataSource {
    private(set) var metrics: [String: MetricSample] = [:]
    private(set) var states: [String: StateValue] = ["audio.volume": .number(40), "audio.muted": .bool(false)]
    var available: Set<String> = ["media.key", "audio.setVolume", "audio.setMute"]
    private(set) var actionLog: [String] = []

    @ObservationIgnored private var task: Task<Void, Never>?

    init() {
        for _ in 0..<60 { tick() }
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }

    private func walk(_ id: String, start: Double, step: Double, range: ClosedRange<Double>) -> Double {
        let last = metrics[id]?.value ?? start
        return min(max(last + Double.random(in: -step...step), range.lowerBound), range.upperBound)
    }

    private func push(_ id: String, _ value: Double) {
        var history = metrics[id]?.history ?? []
        history.append(value)
        if history.count > 120 { history.removeFirst(history.count - 120) }
        metrics[id] = MetricSample(value: value, history: history)
    }

    private func tick() {
        push("cpu.total", walk("cpu.total", start: 35, step: 12, range: 2...100))
        let memory = walk("memory.usedPercent", start: 62, step: 3, range: 30...99)
        push("memory.usedPercent", memory)
        push("memory.used", memory / 100 * 17_179_869_184)   // 16 GiB Mac
        push("net.en0.rx", walk("net.en0.rx", start: 2_000_000, step: 900_000, range: 0...40_000_000))
        push("net.en0.tx", walk("net.en0.tx", start: 300_000, step: 150_000, range: 0...8_000_000))
        push("power.level", walk("power.level", start: 80, step: 0.2, range: 0...100))
    }

    // MARK: WidgetDataSource

    func sample(for metric: String) -> MetricSample? { metrics[metric] }
    func state(for path: String) -> StateValue? { states[path] }
    func isAvailable(_ operation: String) -> Bool { available.contains(operation) }

    func perform(_ action: ActionRef, controlValue: ParamValue?) {
        let params = action.resolvedParams(controlValue: controlValue)
        let text = params.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
        let time = Date().formatted(date: .omitted, time: .standard)
        actionLog.insert("\(time)  would call \(action.op) {\(text)}", at: 0)
        // What the agent would do, so the bound controls follow.
        switch (action.op, params["value"], params["muted"]) {
        case let ("audio.setVolume", .number(volume)?, _): states["audio.volume"] = .number(volume)
        case let ("audio.setMute", _, .bool(muted)?): states["audio.muted"] = .bool(muted)
        default: break
        }
    }
}
