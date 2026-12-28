import BridgeProtocol
import Foundation

/// Album covers and app icons by operation and id, newest last (a few covers
/// and the icons of the app lists).
@MainActor
final class ArtworkCache {
    static let capacity = 64
    private var pictures: [(key: String, data: Data)] = []

    func picture(op: String, id: String) -> Data? {
        pictures.first { $0.key == Self.key(op, id) }?.data
    }

    func store(_ data: Data, op: String, id: String) {
        let key = Self.key(op, id)
        pictures.removeAll { $0.key == key }
        pictures.append((key, data))
        if pictures.count > Self.capacity { pictures.removeFirst(pictures.count - Self.capacity) }
    }

    func removeAll() { pictures = [] }

    private static func key(_ op: String, _ id: String) -> String { "\(op)|\(id)" }
}
