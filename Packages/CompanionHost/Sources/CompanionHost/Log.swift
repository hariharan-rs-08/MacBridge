import os

/// Unified-log channels for this package. Every MacBridge logger uses the
/// subsystem `com.macbridge`; filter with
/// `log stream --level debug --predicate 'subsystem == "com.macbridge"'`
/// or in Console.app.
enum Log {
    static let controller = Logger(subsystem: "com.macbridge", category: "controller")
    static let pairing = Logger(subsystem: "com.macbridge", category: "pairing")
    static let discovery = Logger(subsystem: "com.macbridge", category: "discovery")
    static let widgets = Logger(subsystem: "com.macbridge", category: "widgets")
    static let dashboards = Logger(subsystem: "com.macbridge", category: "dashboards")
    static let automations = Logger(subsystem: "com.macbridge", category: "automations")
}
