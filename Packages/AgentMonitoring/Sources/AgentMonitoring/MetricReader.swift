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
    private var lastTicks: (at: TimeInterval, value: [CPUTicks])?
    private var lastNetwork: (at: TimeInterval, value: [String: InterfaceCounters])?
    private var lastDisk: (at: TimeInterval, value: [UInt64: DriveCounters])?
    /// The last answer per rate group, given again for a read within
    /// `minimumWindow` (two reads milliseconds apart give noise).
    private var lastAnswer: [MetricGroup: (at: TimeInterval, values: [MetricValue])] = [:]
    private let uptime: @Sendable () -> TimeInterval

    /// A rate over less than this is noise: the last answer is reused.
    static let minimumWindow: TimeInterval = 0.2
    /// A rate over more than this isn't "now" (nobody watched for an hour):
    /// the baseline starts again. Above the slowest interval (60 s).
    static let maximumWindow: TimeInterval = 75
    /// Groups whose values are rates between two reads.
    public static let rateGroups: Set<MetricGroup> = [.cpu, .network, .disk]
    /// Failure kinds already logged: each is logged once, not per sample.
    private var reportedFailures: Set<String> = []

    public init(uptime: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.uptime = uptime
    }

    /// Logs a reader failure the first time it happens (called under `lock`).
    private func reportOnce(_ kind: String) {
        guard reportedFailures.insert(kind).inserted else { return }
        Log.monitoring.error("Metric reader failed: \(kind, privacy: .public); its metrics show as unavailable (logged once)")
    }

    public func read(_ group: MetricGroup) -> [MetricValue] {
        lock.withLock {
            let now = uptime()
            let isRate = Self.rateGroups.contains(group)
            if isRate, let last = lastAnswer[group], now - last.at < Self.minimumWindow { return last.values }
            let values: [MetricValue] = switch group {
            case .cpu: cpu(now)
            case .memory: memory()
            case .network: network(now)
            case .disk: disk(now)
            case .power: power()
            case .thermal: [MetricValue(id: "thermal.state", value: .level(PowerSampler.thermal), source: "ProcessInfo.thermalState")]
            case .unknown: []
            }
            if isRate { lastAnswer[group] = (now, values) }
            return values
        }
    }

    /// Seconds since `baseline`, when it is recent enough for a rate "now".
    private static func window<T>(_ baseline: (at: TimeInterval, value: T)?, now: TimeInterval) -> (seconds: TimeInterval, value: T)? {
        guard let baseline else { return nil }
        let seconds = now - baseline.at
        guard seconds >= minimumWindow, seconds <= maximumWindow else { return nil }
        return (seconds, baseline.value)
    }

    private func cpu(_ now: TimeInterval) -> [MetricValue] {
        let ticks = CPUSampler.ticks()
        if ticks.isEmpty { reportOnce("cpu (host_processor_info)") }
        let baseline = Self.window(lastTicks, now: now)
        lastTicks = ticks.isEmpty ? nil : (now, ticks)
        guard let previous = baseline?.value, previous.count == ticks.count, !ticks.isEmpty else {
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

    private func network(_ now: TimeInterval) -> [MetricValue] {
        // Physical interfaces only: tunnels and bridges carry the same bytes again.
        let counters = NetworkSampler.counters().filter { $0.key.hasPrefix("en") }
        if counters.isEmpty { reportOnce("network (no en* interface counters)") }
        let baseline = Self.window(lastNetwork, now: now)
        lastNetwork = (now, counters)
        guard let (seconds, before) = baseline else {
            return ["net.rx", "net.tx"].map { MetricValue(id: $0, value: nil, availability: .unsupported, source: "IFMIB_IFDATA") }
        }
        // Per interface, and only interfaces in both reads: one that came or
        // went (a USB Ethernet adapter) must not show as a jump in the total.
        let deltas = Self.networkDeltas(before: before, now: counters)
        var values = [
            MetricValue(id: "net.rx", value: .bytesPerSecond(Double(deltas.values.reduce(0) { $0 + $1.rx }) / seconds), source: "IFMIB_IFDATA"),
            MetricValue(id: "net.tx", value: .bytesPerSecond(Double(deltas.values.reduce(0) { $0 + $1.tx }) / seconds), source: "IFMIB_IFDATA"),
        ]
        for (name, delta) in deltas.sorted(by: { $0.key < $1.key }) {
            values.append(MetricValue(id: "net.\(name).rx", value: .bytesPerSecond(Double(delta.rx) / seconds), source: "IFMIB_IFDATA"))
            values.append(MetricValue(id: "net.\(name).tx", value: .bytesPerSecond(Double(delta.tx) / seconds), source: "IFMIB_IFDATA"))
        }
        return values
    }

    /// Bytes moved per interface between two reads. A counter that went
    /// down was reset (the interface came back): it counts from zero.
    static func networkDeltas(before: [String: InterfaceCounters], now: [String: InterfaceCounters]) -> [String: InterfaceCounters] {
        var result: [String: InterfaceCounters] = [:]
        for (name, current) in now {
            guard let previous = before[name] else { continue }
            result[name] = InterfaceCounters(rx: current.rx >= previous.rx ? current.rx - previous.rx : current.rx,
                                             tx: current.tx >= previous.tx ? current.tx - previous.tx : current.tx)
        }
        return result
    }

    private func disk(_ now: TimeInterval) -> [MetricValue] {
        var values: [MetricValue] = []
        let boot = DiskSampler.capacity()
        if let boot {
            // The startup volume, unsuffixed (renderer level 1 widgets).
            values += Self.capacityValues(boot, suffix: "")
        } else {
            reportOnce("disk capacity (volume resource values)")
        }
        // Every mounted local volume, by ID (Disk's volume option).
        for volume in DiskSampler.volumes() {
            guard let capacity = volume.path == "/" ? boot : DiskSampler.capacity(of: volume.path) else { continue }
            values += Self.capacityValues(capacity, suffix: "." + volume.id)
        }
        let drives = DiskSampler.driveCounters()
        let baseline = Self.window(lastDisk, now: now)
        lastDisk = (now, drives)
        guard let (seconds, before) = baseline else {
            return values + ["disk.read", "disk.write"].map { MetricValue(id: $0, value: nil, availability: .unsupported, source: "IOBlockStorageDriver") }
        }
        // Per drive, and only drives in both reads: a disk attached or
        // ejected in between must not show as a jump.
        var read: UInt64 = 0, written: UInt64 = 0
        for (id, current) in drives {
            guard let previous = before[id] else { continue }
            read += current.read >= previous.read ? current.read - previous.read : 0
            written += current.written >= previous.written ? current.written - previous.written : 0
        }
        values.append(MetricValue(id: "disk.read", value: .bytesPerSecond(Double(read) / seconds), source: "IOBlockStorageDriver"))
        values.append(MetricValue(id: "disk.write", value: .bytesPerSecond(Double(written) / seconds), source: "IOBlockStorageDriver"))
        return values
    }

    /// `disk.total`, `disk.available`, `disk.used` (bytes), `disk.usedPercent`, with `suffix` (".boot", ".<uuid>").
    static func capacityValues(_ capacity: DiskCapacity, suffix: String) -> [MetricValue] {
        // "Available" as Finder shows it (purgeable space counts as free).
        // Some volumes (exFAT, some USB drives) report 0 for that: then what
        // is free right now, or they would all show as 100% used.
        let free = capacity.availableForImportantUsage > 0 ? capacity.availableForImportantUsage : capacity.availableNow
        let total = max(0, capacity.total), available = max(0, min(free, capacity.total))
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
