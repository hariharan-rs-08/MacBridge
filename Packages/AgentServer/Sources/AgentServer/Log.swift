import os

/// Unified-log channels for this package. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    static let server = Logger(subsystem: "com.macbridge", category: "server")
    static let session = Logger(subsystem: "com.macbridge", category: "session")
    static let pairing = Logger(subsystem: "com.macbridge", category: "pairing")
    static let rpc = Logger(subsystem: "com.macbridge", category: "rpc")
    static let devices = Logger(subsystem: "com.macbridge", category: "devices")
    static let discovery = Logger(subsystem: "com.macbridge", category: "discovery")
}
