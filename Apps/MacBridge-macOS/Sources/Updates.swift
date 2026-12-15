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
              let key = info["SUPublicEDKey"] as? String, !key.isEmpty else {
            Log.updates.info("Updates off: this build has no HTTPS appcast URL or update key")
            return
        }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        Log.updates.notice("Sparkle updater started")
    }

    func checkNow() {
        Log.updates.info("Checking for updates (\(self.controller == nil ? "updater off" : "updater on", privacy: .public))")
        controller?.checkForUpdates(nil)
    }
}
