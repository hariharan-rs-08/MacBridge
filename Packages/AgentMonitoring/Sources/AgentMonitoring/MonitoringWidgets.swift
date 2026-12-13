import BridgeProtocol

/// The monitoring widgets in the agent's catalog (ADR-020): the iPhone draws
/// them with renderer level 1; changing them needs no iPhone update.
public enum MonitoringWidgets {
    static let usage = [Threshold(atLeast: 70, level: .warning), Threshold(atLeast: 90, level: .critical)]

    public static let cpu = WidgetDefinition(
        id: "cpu.overview", title: "CPU",
        root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .stack(StackNode(axis: .horizontal, children: [
                .gauge(GaugeNode(label: "CPU", bind: .metric("cpu.total"), range: [0, 100], format: .percent, thresholds: usage)),
                .stack(StackNode(axis: .vertical, spacing: .small, children: [
                    .value(ValueNode(label: "User", bind: .metric("cpu.user"), format: .percent)),
                    .value(ValueNode(label: "System", bind: .metric("cpu.system"), format: .percent)),
                ])),
            ])),
            .chart(ChartNode(label: "CPU history", bind: .metric("cpu.total"), kind: .area, windowSeconds: 60, range: [0, 100], format: .percent)),
        ])))

    public static let memory = WidgetDefinition(
        id: "memory.overview", title: "Memory",
        root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .progress(ProgressNode(label: "Used", bind: .metric("memory.usedPercent"), range: [0, 100], format: .percent)),
            .value(ValueNode(label: "Memory used", bind: .metric("memory.used"), format: .bytes)),
            .value(ValueNode(label: "Compressed", bind: .metric("memory.compressed"), format: .bytes)),
            .value(ValueNode(label: "Swap", bind: .metric("memory.swapUsed"), format: .bytes)),
            .stack(StackNode(axis: .horizontal, children: [
                .text(TextNode(text: "Pressure", style: .caption)),
                .badge(BadgeNode(bind: .metric("memory.pressure"))),
            ])),
        ])))

    public static let network = WidgetDefinition(
        id: "network.overview", title: "Network",
        root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .value(ValueNode(label: "Down", bind: .metric("net.rx"), format: .bytesPerSecond)),
            .value(ValueNode(label: "Up", bind: .metric("net.tx"), format: .bytesPerSecond)),
            .chart(ChartNode(label: "Download history", bind: .metric("net.rx"), kind: .line, windowSeconds: 60, format: .bytesPerSecond)),
        ])))

    public static let disk = WidgetDefinition(
        id: "disk.overview", title: "Disk",
        root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .progress(ProgressNode(label: "Used", bind: .metric("disk.usedPercent"), range: [0, 100], format: .percent)),
            .value(ValueNode(label: "Available", bind: .metric("disk.available"), format: .bytes)),
            .value(ValueNode(label: "Read", bind: .metric("disk.read"), format: .bytesPerSecond)),
            .value(ValueNode(label: "Write", bind: .metric("disk.write"), format: .bytesPerSecond)),
        ])))

    public static let power = WidgetDefinition(
        id: "power.overview", title: "Battery",
        root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
            .progress(ProgressNode(label: "Battery", bind: .metric("power.battery"), range: [0, 100], format: .percent)),
            .stack(StackNode(axis: .horizontal, children: [
                .text(TextNode(text: "Thermal state", style: .caption)),
                .badge(BadgeNode(bind: .metric("thermal.state"))),
            ])),
        ])))

    public static let all = [cpu, memory, network, disk, power]

    /// The metric group a metric ID belongs to (companions subscribe by group).
    public static func group(of metric: String) -> MetricGroup? { MetricGroup(metricID: metric) }
}
