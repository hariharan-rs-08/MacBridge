import BridgeProtocol
import CompanionRenderer
import Foundation

/// What the app says about an action: before it (the confirmation sheet) and
/// when it failed. Pure, so it can be tested without a session.
enum ActionWording {
    /// The confirmation sheet's words (design S13Confirm).
    static func confirmation(_ action: ActionRef, _ row: Row?, macName: String?) -> (title: String, body: String, button: String) {
        let mac = macName.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "the Mac")
        switch action.op {
        case "processes.quit":
            let app = rowName(row)
            return (app.map { String(localized: "Quit “\($0)” on \(mac)?") } ?? String(localized: "Quit this app on \(mac)?"),
                    String(localized: "This happens on \(mac). Unsaved work in the app may be lost."),
                    app.map { String(localized: "Quit \($0)") } ?? String(localized: "Quit App"))
        default:
            return (String(localized: "Do this on \(mac)?"),
                    String(localized: "This happens on \(mac)."),
                    String(localized: "Continue"))
        }
    }

    /// The reason line for a failed action: "Couldn’t quit Xcode." and the
    /// Mac's explanation when it gave one (S14Fail).
    static func failure(_ action: ActionRef, _ row: Row?, macMessage: String?, macName: String?) -> String {
        let what = sentence(action, rowName(row))
        guard var reason = macMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else {
            let mac = macName.flatMap { $0.isEmpty ? nil : $0 }
            return what + " " + (mac.map { String(localized: "\($0) didn’t answer.") } ?? String(localized: "The Mac didn’t answer."))
        }
        if let first = reason.first, first.isLowercase { reason = first.uppercased() + reason.dropFirst() }
        if let last = reason.last, !".!?…".contains(last) { reason += "." }
        return what + " " + reason
    }

    /// The Mac's own sentence (`ActionRef.failureText`, level 7), unless it
    /// names a row that has no label; else one for older Mac apps.
    private static func sentence(_ action: ActionRef, _ name: String?) -> String {
        if let text = action.failureText {
            if let name { return text.replacingOccurrences(of: ActionRef.labelPlaceholder, with: name) }
            if !text.contains(ActionRef.labelPlaceholder) { return text }
        }
        return switch action.op {
        case "processes.quit": name.map { String(localized: "Couldn’t quit \($0).") } ?? String(localized: "Couldn’t quit the app.")
        case "apps.launch": name.map { String(localized: "Couldn’t open \($0).") } ?? String(localized: "Couldn’t open the app.")
        case "shortcuts.run", "automations.run": name.map { String(localized: "Couldn’t run “\($0)”.") } ?? String(localized: "Couldn’t run it.")
        case "developer.simulators.boot": name.map { String(localized: "Couldn’t boot \($0).") } ?? String(localized: "Couldn’t boot the simulator.")
        case "developer.simulators.shutdown": name.map { String(localized: "Couldn’t shut down \($0).") } ?? String(localized: "Couldn’t shut down the simulator.")
        case "audio.setOutput": name.map { String(localized: "Couldn’t switch to \($0).") } ?? String(localized: "Couldn’t switch the sound output.")
        default: String(localized: "That didn’t work.")
        }
    }

    private static func rowName(_ row: Row?) -> String? {
        if case let .string(label)? = row?["label"], !label.isEmpty { label } else { nil }
    }
}
