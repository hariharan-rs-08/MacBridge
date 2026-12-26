import BridgeProtocol

/// The monitoring widgets in the agent's catalog (ADR-020). `root` is what
/// renderer level 1 draws: the medium layout, without level-2 features.
/// Level 2 also reads `summary`, `symbol`, `sizes`, `layouts` and `options`
/// (design boards WCpu, WMemory, WNetwork, WDisk, WBattery; S08AddWidget
/// for the one-line summaries, S08Options for Disk's options).
public enum MonitoringWidgets {
    static let usage = [Threshold(atLeast: 70, level: .warning), Threshold(atLeast: 90, level: .critical)]
    static let fiveMinutes = 300

    static func caption(_ text: String) -> UINode { .text(TextNode(text: text, style: .caption)) }
    static func vstack(_ children: [UINode], _ spacing: Spacing = .small) -> UINode {
        .stack(StackNode(axis: .vertical, spacing: spacing, children: children))
    }
    static func hstack(_ children: [UINode], _ spacing: Spacing? = nil) -> UINode {
        .stack(StackNode(axis: .horizontal, spacing: spacing, children: children))
    }

    // MARK: - CPU

    static let cpuGauge: UINode = .gauge(GaugeNode(label: "CPU", bind: .metric("cpu.total"), range: [0, 100], format: .percent, thresholds: usage))
    static let cpuUser: UINode = .value(ValueNode(label: "User", bind: .metric("cpu.user"), format: .percent))
    static let cpuSystem: UINode = .value(ValueNode(label: "System", bind: .metric("cpu.system"), format: .percent))
    static let cpuChart: UINode = .chart(ChartNode(label: "CPU over the last 5 minutes", bind: .metric("cpu.total"), kind: .area,
                                                   windowSeconds: fiveMinutes, range: [0, 100], format: .percent))

    static let cpuMedium = hstack([cpuGauge, vstack([cpuUser, cpuSystem, cpuChart, caption("Last 5 minutes")])])

    public static let cpu = WidgetDefinition(
        id: "cpu.overview", title: "CPU", root: cpuMedium,
        // No small: the gauge, User and System don't fit half a row (2026-12-26).
        summary: "Load now and over the last minutes", symbol: "cpu", sizes: [.medium, .large],
        layouts: [
            .medium: cpuMedium,
            .large: vstack([
                hstack([cpuGauge, vstack([cpuUser, cpuSystem, .value(ValueNode(label: "Idle", bind: .metric("cpu.idle"), format: .percent))])]),
                cpuChart,
                .chart(ChartNode(label: "System CPU over the last 5 minutes", bind: .metric("cpu.system"), kind: .line,
                                 windowSeconds: fiveMinutes, range: [0, 100], format: .percent)),
                hstack([caption("5 min ago"), caption("Now")]),
            ], .medium),
        ])

    // MARK: - Memory

    static let memoryRows: [UINode] = [
        .value(ValueNode(label: "Used", bind: .metric("memory.used"), format: .bytes)),
        .value(ValueNode(label: "Compressed", bind: .metric("memory.compressed"), format: .bytes)),
        .value(ValueNode(label: "Swap", bind: .metric("memory.swapUsed"), format: .bytes)),
    ]
    /// Pressure in the card's title row ("Normal" green, "Warning" orange, "Critical" red).
    static let memoryPressureChip: UINode = .badge(BadgeNode(bind: .metric("memory.pressure"), inTitleRow: true))
    // The bar's own "83% Used" is the big number; no second percentage.
    static let memoryMedium = vstack([
        .progress(ProgressNode(label: "Used", bind: .metric("memory.usedPercent"), range: [0, 100], format: .percent)),
    ] + memoryRows + [memoryPressureChip])

    public static let memory = WidgetDefinition(
        id: "memory.overview", title: "Memory",
        root: vstack([
            .progress(ProgressNode(label: "Used", bind: .metric("memory.usedPercent"), range: [0, 100], format: .percent)),
            .value(ValueNode(label: "Memory used", bind: .metric("memory.used"), format: .bytes)),
            .value(ValueNode(label: "Compressed", bind: .metric("memory.compressed"), format: .bytes)),
            .value(ValueNode(label: "Swap", bind: .metric("memory.swapUsed"), format: .bytes)),
            hstack([caption("Pressure"), .badge(BadgeNode(bind: .metric("memory.pressure")))]),
        ]),
        // Medium only (2026-12-26): only CPU, Network, Simulators and Running Apps come large.
        summary: "Used, compressed, swap and pressure", symbol: "memorychip", sizes: [.medium],
        layouts: [
            .medium: memoryMedium,
        ])

    // MARK: - Network

    static let down: UINode = .value(ValueNode(label: "Down", bind: .metric("net.rx"), format: .bytesPerSecond))
    static let up: UINode = .value(ValueNode(label: "Up", bind: .metric("net.tx"), format: .bytesPerSecond))
    static let networkChart: UINode = .chart(ChartNode(label: "Network over the last 5 minutes", bind: .metric("net.rx"), kind: .line,
                                                       windowSeconds: fiveMinutes, format: .bytesPerSecond))
    static let networkMedium = vstack([hstack([down, up]), networkChart,
                                       .chart(ChartNode(label: "Upload over the last 5 minutes", bind: .metric("net.tx"), kind: .line,
                                                        windowSeconds: fiveMinutes, format: .bytesPerSecond)),
                                       caption("Last 5 minutes")])

    public static let network = WidgetDefinition(
        id: "network.overview", title: "Network",
        root: vstack([down, up, networkChart, caption("Last 5 minutes")]),
        summary: "Download and upload speed", symbol: "network", sizes: [.small, .medium, .large],
        layouts: [
            .small: vstack([down, up, networkChart]),
            .medium: networkMedium,
            .large: networkMedium,
        ])

    // MARK: - Disk

    /// Disk's options (S08Options). `warnBelow` is in bytes, so the slider
    /// shows "50 GB" with format `bytes` and the threshold compares it with
    /// `disk.available.<volume>` (bytes) directly.
    public static let diskOptions: [WidgetOption] = [
        .picker("volume", "Disk", default: DiskVolume.bootID, from: .state("disk.volumes")),
        .toggle("freeFirst", "Show free space first", default: false),
        .slider("warnBelow", "Warn when free space is under", default: 50_000_000_000,
                // `bytes`: the options sheet shows it in Finder units already,
                // and level 4 companions don't know `storage`.
                range: 10_000_000_000...200_000_000_000, step: 10_000_000_000, format: .bytes,
                sentence: "Warn when free space is under {value}"),
    ]

    static func diskMetric(_ name: String) -> DataBinding { .metric("disk.\(name).$config.volume") }
    static let diskBar: UINode = .progress(ProgressNode(label: "Used", bind: diskMetric("usedPercent"), range: [0, 100], format: .percent))
    /// Free and used (in the `freeFirst` order), the bar and the size.
    /// `storage` sizes match Finder (1 GB = 1000³ bytes); level 4
    /// companions get `bytes` (1024³) in the fallback.
    static func diskCard(_ format: ValueFormat) -> UINode {
        let free: UINode = .value(ValueNode(label: "Free", bind: diskMetric("available"), format: format,
                                            thresholds: [Threshold(below: 50_000_000_000, level: .warning, configKey: "warnBelow")]))
        let used: UINode = .value(ValueNode(label: "Used", bind: diskMetric("used"), format: format))
        return vstack([
            .stack(StackNode(axis: .vertical, spacing: .small, children: [free, used], when: ConfigCondition(key: "freeFirst", equals: .bool(true)))),
            .stack(StackNode(axis: .vertical, spacing: .small, children: [used, free], when: ConfigCondition(key: "freeFirst", equals: .bool(false)))),
            diskBar,
            .value(ValueNode(label: "Size", bind: diskMetric("total"), format: format)),
        ])
    }

    public static let disk = WidgetDefinition(
        id: "disk.overview", minRendererLevel: 5, title: "Disk",
        // Level 1: the startup volume, no options.
        root: vstack([
            .progress(ProgressNode(label: "Used", bind: .metric("disk.usedPercent"), range: [0, 100], format: .percent)),
            .value(ValueNode(label: "Available", bind: .metric("disk.available"), format: .bytes)),
            .value(ValueNode(label: "Read", bind: .metric("disk.read"), format: .bytesPerSecond)),
            .value(ValueNode(label: "Write", bind: .metric("disk.write"), format: .bytesPerSecond)),
        ]),
        // Level 4 companions keep sizes in 1024³ units.
        fallback: diskCard(.bytes),
        summary: "Space used and free", symbol: "internaldrive", sizes: [.small, .medium],
        layouts: [.small: diskCard(.storage), .medium: diskCard(.storage)],
        options: diskOptions)

    // MARK: - Battery

    /// The previous card (level 3 fallback): "Plugged in" (green) or
    /// "Unplugged" in the card's title row.
    static let batterySource: UINode = .badge(BadgeNode(bind: .metric("power.source"), inTitleRow: true,
                                                         levels: ["Plugged in": .normal]))
    /// Under the bar: "Charging" or "Fully charged" (green) or "Not charging", then the time.
    static let chargeState: UINode = .badge(BadgeNode(bind: .metric("power.chargeState"),
                                                      levels: ["Charging": .normal, "Fully charged": .normal]))
    static let timeLeft: UINode = .badge(BadgeNode(bind: .metric("power.timeLeft")))
    static let batteryMedium = vstack([
        .progress(ProgressNode(label: "Battery", bind: .metric("power.battery"), range: [0, 100], format: .percent)),
        hstack([chargeState, timeLeft]),
        hstack([caption("Thermal state"), .badge(BadgeNode(bind: .metric("thermal.state")))]),
        batterySource,
    ])

    // Level 4 (Figma WBattery, 2026-12-26): one layout for small and medium,
    // in the level's colours only, never the app colour.
    /// `compact` (small): no "Power adapter" line; the chip says "Plugged in".
    static func batteryCard(compact: Bool) -> UINode {
        let suffix = compact ? "Compact" : ""
        return vstack([
        // Title row: the level icon at the start, the plug chip at the end.
        .symbol(SymbolNode(name: "battery.75percent", label: "Battery level", bind: .metric("power.symbol"),
                           inTitleRow: true, levelBind: .metric("power.band"))),
        .badge(BadgeNode(bind: .metric("power.source"), inTitleRow: true,
                         levels: ["Plugged in": .normal, "Unplugged": .warning], style: .chip,
                         symbols: ["Plugged in": "bolt.fill", "Unplugged": "bolt.slash.fill"])),
        .value(ValueNode(label: "Battery", bind: .metric("power.battery"), format: .percent, style: .display)),
        .progress(ProgressNode(label: "Battery", bind: .metric("power.battery"), range: [0, 100], format: .percent,
                               levelBind: .metric("power.band"), barOnly: true)),
        vstack([
            hstack([
                .value(ValueNode(label: "Status", bind: .metric("power.statusLine"), format: .number, style: .subheadline)),
                .value(ValueNode(label: "Power source", bind: .metric("power.statusInline" + suffix), format: .number, style: .footnote)),
            ], .small),
            .value(ValueNode(label: "Details", bind: .metric("power.statusDetail" + suffix), format: .number, style: .footnote)),
        ]),
        .badge(BadgeNode(bind: .metric("power.lowPower"), levels: ["Low power mode": .warning], style: .banner,
                         symbols: ["Low power mode": "battery.25percent"])),
        ])
    }

    public static let power = WidgetDefinition(
        id: "power.overview", minRendererLevel: 4, title: "Battery",
        root: vstack([
            .progress(ProgressNode(label: "Battery", bind: .metric("power.battery"), range: [0, 100], format: .percent)),
            hstack([caption("Thermal state"), .badge(BadgeNode(bind: .metric("thermal.state")))]),
        ]),
        // Level 3 companions keep the previous card.
        fallback: batteryMedium,
        summary: "Level, charging and time left", symbol: "battery.75percent", sizes: [.small, .medium],
        layouts: [.small: batteryCard(compact: true), .medium: batteryCard(compact: false)])

    public static let all = [cpu, memory, network, disk, power]

    /// The metric group a metric ID belongs to (companions subscribe by group).
    public static func group(of metric: String) -> MetricGroup? { MetricGroup(metricID: metric) }
}
