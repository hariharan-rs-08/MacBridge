import BridgeProtocol
import CompanionRenderer
import Foundation

/// The metric readings the widgets draw, with the history their charts need.
@MainActor
final class MetricStore {
    private let samples = ObservedValues<MetricSample>()
    /// Text readings ("normal", "nominal") for badges.
    private let levels = ObservedValues<String>()

    func sample(_ metric: String) -> MetricSample? { samples[metric] }
    func level(_ metric: String) -> String? { levels[metric] }

    /// Takes a snapshot, keeping `window` seconds of readings.
    func apply(_ snapshot: MetricsSnapshot, keeping window: TimeInterval) {
        for value in snapshot.values {
            guard value.availability == .available, let reading = value.value else { continue }
            if case let .level(text) = reading {
                levels[value.id] = text
            } else if let number = reading.number {
                var sample = samples[value.id] ?? MetricSample(value: number)
                sample.record(number, at: snapshot.time(of: value.id), keeping: window)
                samples[value.id] = sample
            }
        }
    }

    func removeAll() {
        samples.removeAll()
        levels.removeAll()
    }
}
