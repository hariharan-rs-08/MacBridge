import os

/// Unified-log channels for the iOS app target. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    static let app = Logger(subsystem: "com.macbridge", category: "app")
    static let ui = Logger(subsystem: "com.macbridge", category: "ui")
}
