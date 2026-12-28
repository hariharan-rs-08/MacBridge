import BridgeProtocol
import Foundation

/// The Mac's state as the widgets show it: what the Mac reported, except
/// where an action just sent leads to another value (`ActionRef.expect`,
/// level 6: Play becomes Pause at once), until the Mac agrees, the action
/// fails or `ActionRef.expectationSeconds` pass.
@MainActor
final class StateStore {
    private var reported: [String: StateItem] = [:]
    private var expected: [String: (item: StateItem, generation: Int)] = [:]
    private var generations = 0
    private let shown = ObservedValues<StateItem>()

    subscript(path: String) -> StateItem? { shown[path] }

    /// The Mac's full state for the subscribed topics.
    func replace(with values: [String: StateItem]) {
        let paths = Set(reported.keys).union(values.keys)
        reported = values
        update(paths)
    }

    /// Newer values for some paths.
    func merge(_ values: [String: StateItem]) {
        reported.merge(values) { _, new in new }
        update(Set(values.keys))
    }

    /// Shows `values` until the Mac says so too; returns what `drop` needs.
    func expect(_ values: [String: ParamValue]?) -> Int? {
        guard let values, !values.isEmpty else { return nil }
        generations += 1
        let generation = generations
        for (path, value) in values {
            let item: StateItem = switch value {
            case let .string(text): .text(text)
            case let .number(number): .number(number)
            case let .bool(flag): .bool(flag)
            }
            if reported[path] != item { expected[path] = (item, generation) }
        }
        update(Set(values.keys))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(ActionRef.expectationSeconds))
            self?.drop(generation)
        }
        return generation
    }

    /// Gives up on an expectation: the Mac's values show again.
    func drop(_ generation: Int?) {
        guard let generation else { return }
        let paths = Set(expected.filter { $0.value.generation == generation }.keys)
        guard !paths.isEmpty else { return }
        for path in paths { expected[path] = nil }
        update(paths)
        Log.widgets.debug("Expected state given up: showing the Mac's")
    }

    func removeAll() {
        reported = [:]
        expected = [:]
        shown.removeAll()
    }

    private func update(_ paths: Set<String>) {
        for path in paths {
            if let item = expected[path]?.item, reported[path] == item { expected[path] = nil }
            shown[path] = expected[path]?.item ?? reported[path]
        }
    }
}
