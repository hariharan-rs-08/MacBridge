import Foundation

/// The agent's own cost (docs 1.8 targets), for diagnostics and tests.
public enum ProcessCost {
    /// CPU seconds used by this process so far (user + system).
    public static var cpuSeconds: Double { SelfUsage.cpuSeconds() }
    /// Memory footprint as Activity Monitor shows it, in bytes.
    public static var footprint: UInt64 { SelfUsage.footprint() }
}
