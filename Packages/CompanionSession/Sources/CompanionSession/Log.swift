import os

/// Unified-log channels for this package. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    static let pairing = Logger(subsystem: "com.macbridge", category: "pairing")
    static let session = Logger(subsystem: "com.macbridge", category: "session")
    static let connection = Logger(subsystem: "com.macbridge", category: "connection")
    static let rpc = Logger(subsystem: "com.macbridge", category: "rpc")
    static let usb = Logger(subsystem: "com.macbridge", category: "usb")
    static let credentials = Logger(subsystem: "com.macbridge", category: "credentials")
}
