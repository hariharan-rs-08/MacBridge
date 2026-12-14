import Foundation
import Sparkle

/// Mac updates through Sparkle 2 (decision log): on only when the build
/// carries an appcast URL and an EdDSA public key, which come with
/// Developer ID signing. Development builds don't update themselves.
@MainActor
final class Updates {
    static let shared = Updates()
    private var controller: SPUStandardUpdaterController?

    var isAvailable: Bool { controller != nil }

    func start() {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let feed = info["SUFeedURL"] as? String, !feed.isEmpty, feed.hasPrefix("https://"),
              let key = info["SUPublicEDKey"] as? String, !key.isEmpty else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    func checkNow() { controller?.checkForUpdates(nil) }
}
