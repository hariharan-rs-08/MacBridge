import BridgeProtocol
import CompanionRenderer
import Foundation

extension LiveWidgets {
    /// Screenshots and UI tests: a small catalog with moving values, no Mac.
    public func loadDemo() {
        let usage = [Threshold(atLeast: 70, level: .warning), Threshold(atLeast: 90, level: .critical)]
        let demo = WidgetCatalog(catalogVersion: 1, widgets: [
            WidgetDefinition(id: "cpu.overview", title: "CPU", root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
                .gauge(GaugeNode(label: "CPU", bind: .metric("cpu.total"), range: [0, 100], format: .percent, thresholds: usage)),
                .chart(ChartNode(label: "CPU history", bind: .metric("cpu.total"), kind: .area, windowSeconds: 60, range: [0, 100], format: .percent)),
            ]))),
            WidgetDefinition(id: "memory.overview", title: "Memory", root: .stack(StackNode(axis: .vertical, spacing: .small, children: [
                .progress(ProgressNode(label: "Used", bind: .metric("memory.usedPercent"), range: [0, 100], format: .percent)),
                .value(ValueNode(label: "Memory used", bind: .metric("memory.used"), format: .bytes)),
                .badge(BadgeNode(bind: .state("memory.pressure"))),
            ]))),
        ])
        if let message = try? UICatalog.encoding(demo), let definition = message.definition {
            catalog.show(definition: definition)
        }
        let now = Date()
        for step in 0..<40 {
            let value = 35 + 20 * sin(Double(step) / 4)
            apply(MetricsSnapshot(capturedAt: now.addingTimeInterval(Double(step - 39) * 2), values: [
                MetricValue(id: "cpu.total", value: .percent(value), source: "demo"),
                MetricValue(id: "memory.usedPercent", value: .percent(68), source: "demo"),
                MetricValue(id: "memory.used", value: .bytes(11 << 30), source: "demo"),
                MetricValue(id: "memory.pressure", value: .level("normal"), source: "demo"),
            ]))
        }
    }
}
