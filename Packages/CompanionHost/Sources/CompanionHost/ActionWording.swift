import BridgeProtocol
import CompanionRenderer
import Foundation

/// What the app says about an action: before it (the confirmation sheet) and
/// when it failed. Pure, so it can be tested without a session.
enum ActionWording {
    /// The confirmation sheet's words (design S13Confirm).
    static func confirmation(_ action: ActionRef, _ row: Row?, macName: String?) -> (title: String, body: String, button: String) {
        let mac = macName.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "the Mac", bundle: .module)
        switch action.op {
        case "processes.quit":
            let app = rowName(row)
            return (app.map { String(localized: "Quit “\($0)” on \(mac)?", bundle: .module) } ?? String(localized: "Quit this app on \(mac)?", bundle: .module),
                    String(localized: "This happens on \(mac). Unsaved work in the app may be lost.", bundle: .module),
                    app.map { String(localized: "Quit \($0)", bundle: .module) } ?? String(localized: "Quit App", bundle: .module))
        case "servers.stop":
            let server = rowName(row)
            return (server.map { String(localized: "Stop “\($0)” on \(mac)?", bundle: .module) } ?? String(localized: "Stop this server on \(mac)?", bundle: .module),
                    String(localized: "The server and the command that started it stop. Anything using it loses its connection.", bundle: .module),
                    String(localized: "Stop Server", bundle: .module))
        case "servers.restart":
            let server = rowName(row)
            return (server.map { String(localized: "Restart “\($0)” on \(mac)?", bundle: .module) } ?? String(localized: "Restart this server on \(mac)?", bundle: .module),
                    String(localized: "The server stops, then its command runs again in a new Terminal window on \(mac).", bundle: .module),
                    String(localized: "Restart", bundle: .module))
        case "bluetooth.disconnectInput":
            let device = rowName(row)
            return (device.map { String(localized: "Disconnect “\($0)” from \(mac)?", bundle: .module) } ?? String(localized: "Disconnect this device from \(mac)?", bundle: .module),
                    String(localized: "If it’s the only keyboard, mouse or trackpad, you may need to reconnect it at \(mac) (press a key or click).", bundle: .module),
                    String(localized: "Disconnect", bundle: .module))
        default:
            return (String(localized: "Do this on \(mac)?", bundle: .module),
                    String(localized: "This happens on \(mac).", bundle: .module),
                    String(localized: "Continue", bundle: .module))
        }
    }

    /// The reason line for a failed action: "Couldn’t quit Xcode." and the
    /// Mac's explanation when it gave one (S14Fail).
    static func failure(_ action: ActionRef, _ row: Row?, macMessage: String?, macName: String?) -> String {
        let what = sentence(action, rowName(row))
        guard var reason = macMessage?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else {
            let mac = macName.flatMap { $0.isEmpty ? nil : $0 }
            return what + " " + (mac.map { String(localized: "\($0) didn’t answer.", bundle: .module) } ?? String(localized: "The Mac didn’t answer.", bundle: .module))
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
        case "processes.quit": name.map { String(localized: "Couldn’t quit \($0).", bundle: .module) } ?? String(localized: "Couldn’t quit the app.", bundle: .module)
        case "apps.launch": name.map { String(localized: "Couldn’t open \($0).", bundle: .module) } ?? String(localized: "Couldn’t open the app.", bundle: .module)
        case "shortcuts.run", "automations.run": name.map { String(localized: "Couldn’t run “\($0)”.", bundle: .module) } ?? String(localized: "Couldn’t run it.", bundle: .module)
        case "developer.simulators.boot": name.map { String(localized: "Couldn’t boot \($0).", bundle: .module) } ?? String(localized: "Couldn’t boot the simulator.", bundle: .module)
        case "developer.simulators.shutdown": name.map { String(localized: "Couldn’t shut down \($0).", bundle: .module) } ?? String(localized: "Couldn’t shut down the simulator.", bundle: .module)
        case "servers.stop": name.map { String(localized: "Couldn’t stop \($0).", bundle: .module) } ?? String(localized: "Couldn’t stop the server.", bundle: .module)
        case "servers.restart": name.map { String(localized: "Couldn’t restart \($0).", bundle: .module) } ?? String(localized: "Couldn’t restart the server.", bundle: .module)
        case "bluetooth.connect": name.map { String(localized: "Couldn’t connect \($0).", bundle: .module) } ?? String(localized: "Couldn’t connect the device.", bundle: .module)
        case "bluetooth.disconnect", "bluetooth.disconnectInput":
            name.map { String(localized: "Couldn’t disconnect \($0).", bundle: .module) } ?? String(localized: "Couldn’t disconnect the device.", bundle: .module)
        case "audio.setOutput": name.map { String(localized: "Couldn’t switch to \($0).", bundle: .module) } ?? String(localized: "Couldn’t switch the sound output.", bundle: .module)
        default: String(localized: "That didn’t work.", bundle: .module)
        }
    }

    private static func rowName(_ row: Row?) -> String? {
        if case let .string(label)? = row?["label"], !label.isEmpty { label } else { nil }
    }
}
