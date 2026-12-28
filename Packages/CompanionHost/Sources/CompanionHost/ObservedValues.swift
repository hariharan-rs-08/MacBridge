import Observation

/// Values by key, each observed on its own: a view that reads one key is
/// drawn again only when that key's value changes, not on every update.
@MainActor
final class ObservedValues<Value: Equatable> {
    @MainActor
    @Observable
    final class Cell {
        var value: Value?
        init(_ value: Value? = nil) { self.value = value }
    }

    private var cells: [String: Cell] = [:]

    /// Reading a key nobody has set yet still observes it, so its first
    /// value is drawn.
    subscript(key: String) -> Value? {
        get { cell(key).value }
        set {
            let cell = cell(key)
            if cell.value != newValue { cell.value = newValue }
        }
    }

    /// Clears every value; views that read one are told.
    func removeAll() {
        for cell in cells.values where cell.value != nil { cell.value = nil }
    }

    private func cell(_ key: String) -> Cell {
        if let cell = cells[key] { return cell }
        let cell = Cell()
        cells[key] = cell
        return cell
    }
}
