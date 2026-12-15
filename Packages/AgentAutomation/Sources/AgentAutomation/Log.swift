import os

/// Unified-log channels for this package. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    static let automation = Logger(subsystem: "com.macbridge", category: "automation")
    static let webhook = Logger(subsystem: "com.macbridge", category: "webhook")
}
