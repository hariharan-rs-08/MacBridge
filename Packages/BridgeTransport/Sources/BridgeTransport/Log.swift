import os

/// Unified-log channels for this package. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    static let transport = Logger(subsystem: "com.macbridge", category: "transport")
    static let tls = Logger(subsystem: "com.macbridge", category: "tls")
}
