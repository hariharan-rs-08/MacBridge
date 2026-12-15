import os

/// Unified-log channels for this package. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    static let controller = Logger(subsystem: "com.macbridge", category: "controller")
    static let network = Logger(subsystem: "com.macbridge", category: "network")
    static let pairing = Logger(subsystem: "com.macbridge", category: "pairing")
    static let identity = Logger(subsystem: "com.macbridge", category: "identity")
    static let devices = Logger(subsystem: "com.macbridge", category: "devices")
}
