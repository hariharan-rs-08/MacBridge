import os

/// Unified-log channels for this package. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    static let controls = Logger(subsystem: "com.macbridge", category: "controls")
    static let developer = Logger(subsystem: "com.macbridge", category: "developer")
    static let claude = Logger(subsystem: "com.macbridge", category: "claude")
    static let antigravity = Logger(subsystem: "com.macbridge", category: "antigravity")
    static let servers = Logger(subsystem: "com.macbridge", category: "servers")
    static let bluetooth = Logger(subsystem: "com.macbridge", category: "bluetooth")
    static let macLock = Logger(subsystem: "com.macbridge", category: "maclock")
}
