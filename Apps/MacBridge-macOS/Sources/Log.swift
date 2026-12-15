import os

/// Unified-log channels for the Mac app. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    /// Lifecycle, settings stores, automation and webhook glue.
    static let app = Logger(subsystem: "com.macbridge", category: "app")
    /// Windows, menu actions and choices made in the app's screens.
    static let ui = Logger(subsystem: "com.macbridge", category: "ui")
    static let updates = Logger(subsystem: "com.macbridge", category: "updates")
}
