import BridgeProtocol
import Foundation
import IOKit.ps

/// Reads one metric group. Delta metrics (CPU, network, disk I/O) keep the
/// previous sample, so the first read reports them `unsupported` (docs 4.8).
public protocol MetricReader: Sendable {
    func read(_ group: MetricGroup) -> [MetricValue]
}

/// The real Mac (S6 readers).
public final class SystemMetricReader: MetricReader, @unchecked Sendable {
    private let lock = NSLock()
    private var lastTicks: [CPUTicks]?
    private var lastNetwork: (at: TimeInterval, rx: UInt64, tx: UInt64)?
    private var lastInterfaces: [String: InterfaceCounters] = [:]
    private var lastDisk: (at: TimeInterval, read: UInt64, written: UInt64)?
    /// Failure kinds already logged: each is logged once, not per sample.
    private var reportedFailures: Set<String> = []

    public init() {}

    /// Logs a reader failure the first time it happens (called under `lock`).
    private func reportOnce(_ kind: String) {
        guard reportedFailures.insert(kind).inserted else { return }
        Log.monitoring.error("Metric reader failed: \(kind, privacy: .public); its metrics show as unavailable (logged once)")
    }

    public func read(_ group: MetricGroup) -> [MetricValue] {
        lock.withLock {
            switch group {
            case .cpu: cpu()
            case .memory: memory()
            case .network: network()
            case .disk: disk()
            case .power: power()
            case .thermal: [MetricValue(id: "thermal.state", value: .level(PowerSampler.thermal), source: "ProcessInfo.thermalState")]
            case .unknown: []
            }
        }
    }

    private func cpu() -> [MetricValue] {
        let ticks = CPUSampler.ticks()
        if ticks.isEmpty { reportOnce("cpu (host_processor_info)") }
        defer { lastTicks = ticks }
        guard let previous = lastTicks, previous.count == ticks.count, !ticks.isEmpty else {
            return ["cpu.total", "cpu.user", "cpu.system", "cpu.idle"].map {
                MetricValue(id: $0, value: nil, availability: .unsupported, source: "host_processor_info")
            }
        }
        let usage = CPUSampler.usage(from: previous, to: ticks)
        return [
            MetricValue(id: "cpu.total", value: .percent(usage.busy), source: "host_processor_info"),
            MetricValue(id: "cpu.user", value: .percent(usage.user), source: "host_processor_info"),
            MetricValue(id: "cpu.system", value: .percent(usage.system), source: "host_processor_info"),
            MetricValue(id: "cpu.idle", value: .percent(max(0, 100 - usage.busy)), source: "host_processor_info"),
            MetricValue(id: "cpu.cores", value: .count(ticks.count), source: "host_processor_info"),
        ] + usage.perCore.enumerated().map { index, busy in
            MetricValue(id: "cpu.core.\(index)", value: .percent(busy), source: "host_processor_info")
        }
    }

    private func memory() -> [MetricValue] {
        guard let memory = MemorySampler.read() else {
            reportOnce("memory (host_statistics64)")
            return [MetricValue(id: "memory.used", value: nil, availability: .unsupported, source: "host_statistics64")]
        }
        let source = "host_statistics64"
        return [
            MetricValue(id: "memory.used", value: .bytes(memory.used), source: source),
            MetricValue(id: "memory.total", value: .bytes(memory.physical), source: "hw.memsize"),
            MetricValue(id: "memory.usedPercent", value: .percent(memory.physical > 0 ? Double(memory.used) / Double(memory.physical) * 100 : 0), source: source),
            MetricValue(id: "memory.app", value: .bytes(memory.appMemory), source: source),
            MetricValue(id: "memory.wired", value: .bytes(memory.wired), source: source),
            MetricValue(id: "memory.compressed", value: .bytes(memory.compressed), source: source),
            MetricValue(id: "memory.swapUsed", value: .bytes(memory.swapUsed), source: "vm.swapusage"),
            MetricValue(id: "memory.pressure", value: .level(memory.pressure), source: "kern.memorystatus_vm_pressure_level"),
        ]
    }

    private func network() -> [MetricValue] {
        // Physical interfaces only: tunnels carry the same bytes again.
        let counters = NetworkSampler.counters().filter { $0.key.hasPrefix("en") }
        if counters.isEmpty { reportOnce("network (no en* interface counters)") }
        let rx = counters.values.reduce(0) { $0 &+ $1.rx }, tx = counters.values.reduce(0) { $0 &+ $1.tx }
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastNetwork = (now, rx, tx) }
        guard let last = lastNetwork, now > last.at else {
            lastInterfaces = counters
            return ["net.rx", "net.tx"].map { MetricValue(id: $0, value: nil, availability: .unsupported, source: "IFMIB_IFDATA") }
        }
        let seconds = now - last.at
        defer { lastInterfaces = counters }
        var values = [
            MetricValue(id: "net.rx", value: .bytesPerSecond(Double(rx &- last.rx) / seconds), source: "IFMIB_IFDATA"),
            MetricValue(id: "net.tx", value: .bytesPerSecond(Double(tx &- last.tx) / seconds), source: "IFMIB_IFDATA"),
        ]
        for (name, now) in counters.sorted(by: { $0.key < $1.key }) {
            guard let before = lastInterfaces[name] else { continue }
            values.append(MetricValue(id: "net.\(name).rx", value: .bytesPerSecond(Double(now.rx &- before.rx) / seconds), source: "IFMIB_IFDATA"))
            values.append(MetricValue(id: "net.\(name).tx", value: .bytesPerSecond(Double(now.tx &- before.tx) / seconds), source: "IFMIB_IFDATA"))
        }
        return values
    }

    private func disk() -> [MetricValue] {
        var values: [MetricValue] = []
        if let capacity = DiskSampler.capacity() {
            // The startup volume, unsuffixed (renderer level 1 widgets).
            values += Self.capacityValues(capacity, suffix: "")
        } else {
            reportOnce("disk capacity (volume resource values)")
        }
        // Every mounted local volume, by ID (Disk's volume option).
        for volume in DiskSampler.volumes() {
            guard let capacity = volume.path == "/" ? DiskSampler.capacity() : DiskSampler.capacity(of: volume.path) else { continue }
            values += Self.capacityValues(capacity, suffix: "." + volume.id)
        }
        let io = DiskSampler.ioBytes()
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastDisk, now > last.at {
            let seconds = now - last.at
            values.append(MetricValue(id: "disk.read", value: .bytesPerSecond(Double(io.read &- last.read) / seconds), source: "IOBlockStorageDriver"))
            values.append(MetricValue(id: "disk.write", value: .bytesPerSecond(Double(io.written &- last.written) / seconds), source: "IOBlockStorageDriver"))
        }
        lastDisk = (now, io.read, io.written)
        return values
    }

    /// `disk.total`, `disk.available`, `disk.used` (bytes), `disk.usedPercent`, with `suffix` (".boot", ".<uuid>").
    static func capacityValues(_ capacity: DiskCapacity, suffix: String) -> [MetricValue] {
        let total = max(0, capacity.total), available = max(0, min(capacity.availableForImportantUsage, capacity.total))
        let used = total > 0 ? Double(total - available) / Double(total) * 100 : 0
        return [
            MetricValue(id: "disk.total" + suffix, value: .bytes(UInt64(total)), source: "volumeTotalCapacity"),
            MetricValue(id: "disk.available" + suffix, value: .bytes(UInt64(available)), source: "volumeAvailableCapacityForImportantUsage"),
            MetricValue(id: "disk.used" + suffix, value: .bytes(UInt64(total - available)), source: "volumeTotalCapacity"),
            MetricValue(id: "disk.usedPercent" + suffix, value: .percent(used), source: "volumeTotalCapacity"),
        ]
    }

    private func power() -> [MetricValue] {
        guard let battery = PowerSampler.battery() else {
            // Desktop Macs have no battery (docs Phase 2: availability per model).
            if reportedFailures.insert("battery").inserted { Log.monitoring.info("No internal battery; power.battery is unsupported") }
            return [MetricValue(id: "power.battery", value: nil, availability: .unsupported, source: "IOPowerSources")]
        }
        let state = battery.charging ? "Charging" : battery.source == kIOPSACPowerValue ? (battery.charged ? "Charged" : "Plugged in") : "On battery"
        return [
            MetricValue(id: "power.battery", value: .percent(Double(battery.percent)), source: "IOPowerSources"),
            MetricValue(id: "power.charging", value: .level(battery.charging ? "charging" : "notCharging"), source: "IOPowerSources"),
            MetricValue(id: "power.state", value: .level(state), source: "IOPowerSources"),
            MetricValue(id: "power.detail", value: .level(Self.batteryDetail(battery)), source: "IOPowerSources"),
            // The title row's chip and the line under the bar (WBattery, 2026-12-26).
            MetricValue(id: "power.source", value: .level(battery.source == kIOPSACPowerValue ? "Plugged in" : "Unplugged"),
                        source: "IOPowerSources"),
            MetricValue(id: "power.chargeState", value: .level(Self.chargeState(battery)), source: "IOPowerSources"),
            MetricValue(id: "power.timeLeft", value: .level(Self.timeLeft(battery)), source: "IOPowerSources"),
        ] + Self.batteryCard(battery, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled).map {
            MetricValue(id: $0.id, value: .level($0.text), source: "IOPowerSources")
        } + [

            Self.minutes("power.timeToFull", battery.charging ? battery.minutesToFull : nil),
            Self.minutes("power.timeToEmpty", battery.source == kIOPSBatteryPowerValue ? battery.minutesToEmpty : nil),
        ]
    }
}

extension SystemMetricReader {
    /// The line under the state in the Battery widget: the time to full or
    /// left, or what the state means when macOS has no time (WBattery:
    /// "48 min until full").
    static func batteryDetail(_ battery: BatteryReading) -> String {
        if battery.charging {
            return battery.minutesToFull.map { "\(duration($0)) until full" } ?? "Calculating time to full…"
        }
        if battery.source == kIOPSBatteryPowerValue {
            return battery.minutesToEmpty.map { "\(duration($0)) left" } ?? "Calculating time left…"
        }
        return battery.charged ? "On power adapter" : "Not charging"
    }

    /// "Charging", "Fully charged" or "Not charging".
    static func chargeState(_ battery: BatteryReading) -> String {
        if battery.charging { return "Charging" }
        return battery.source == kIOPSACPowerValue && battery.charged ? "Fully charged" : "Not charging"
    }

    /// The time after the charge state: "48 min until full", "3 h 10 min
    /// left", or nothing when macOS gives no time.
    static func timeLeft(_ battery: BatteryReading) -> String {
        if battery.charging { return battery.minutesToFull.map { "\(duration($0)) until full" } ?? "" }
        if battery.source == kIOPSBatteryPowerValue { return battery.minutesToEmpty.map { "\(duration($0)) left" } ?? "" }
        return ""
    }

    /// The Battery card's lines (design WBattery, 2026-12-26).
    /// - `power.band`: the level's colour, red at 20% or less, orange to 60%, else green.
    /// - `power.symbol`: the battery symbol for the level.
    /// - `power.statusLine` / `power.statusDetail`: "Charging" / "48 mins until full";
    ///   with Low Power Mode on, one line: "Not charging" and `power.statusInline` "• On battery".
    /// - `power.lowPower`: "Low power mode" while it is on, else "".
    static func batteryCard(_ battery: BatteryReading, lowPower: Bool) -> [(id: String, text: String)] {
        let percent = battery.percent
        let band = percent <= 20 ? "critical" : percent <= 60 ? "warning" : "normal"
        let symbol = switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
        let onAC = battery.source == kIOPSACPowerValue
        let line = battery.charging ? "Charging" : onAC && battery.charged ? "Fully charged" : "Not charging"
        let detail: String
        if battery.charging {
            detail = battery.minutesToFull.map { "\(cardDuration($0)) until full" } ?? "Calculating time to full…"
        } else if onAC {
            detail = "Power adapter"
        } else {
            detail = battery.minutesToEmpty.map { "On battery · \(cardDuration($0)) left" } ?? "On battery"
        }
        let source = onAC ? "Power adapter" : "On battery"
        // The small card leaves "Power adapter" out: the chip already says "Plugged in".
        let compactDetail = !battery.charging && onAC ? "" : detail
        return [
            ("power.band", band),
            ("power.symbol", symbol),
            ("power.statusLine", line),
            ("power.statusInline", lowPower ? "• \(source)" : ""),
            ("power.statusDetail", lowPower ? "" : detail),
            ("power.statusInlineCompact", lowPower && !onAC ? "• \(source)" : ""),
            ("power.statusDetailCompact", lowPower ? "" : compactDetail),
            ("power.lowPower", lowPower ? "Low power mode" : ""),
        ]
    }

    /// The card's wording: "1 min", "48 mins", "1 h", "3 h 10 mins".
    static func cardDuration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        let mins = rest == 1 ? "1 min" : "\(rest) mins"
        if hours == 0 { return mins }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(mins)"
    }

    /// "48 min", "1 h", "3 h 10 min".
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// A time left in seconds (`count`, shown with format `duration`);
    /// unsupported when it doesn't apply or macOS is still estimating.
    static func minutes(_ id: String, _ minutes: Int?) -> MetricValue {
        guard let minutes else { return MetricValue(id: id, value: nil, availability: .unsupported, source: "IOPowerSources") }
        return MetricValue(id: id, value: .count(minutes * 60), source: "IOPowerSources")
    }
}

/// Deterministic values for tests and the simulated provider (roadmap Phase 1).
public final class SimulatedMetricReader: MetricReader, @unchecked Sendable {
    private let lock = NSLock()
    private var tick = 0
    public init() {}

    public func read(_ group: MetricGroup) -> [MetricValue] {
        let t = lock.withLock { () -> Int in
            tick += 1
            return tick
        }
        let wave = 50 + 30 * sin(Double(t) / 3)
        switch group {
        case .cpu: return [MetricValue(id: "cpu.total", value: .percent(wave), source: "simulated")]
        case .memory: return [MetricValue(id: "memory.used", value: .bytes(8 << 30), source: "simulated"),
                              MetricValue(id: "memory.total", value: .bytes(16 << 30), source: "simulated")]
        case .network: return [MetricValue(id: "net.rx", value: .bytesPerSecond(wave * 1000), source: "simulated")]
        default: return []
        }
    }
}
