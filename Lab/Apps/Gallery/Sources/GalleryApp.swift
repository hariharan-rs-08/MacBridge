import Charts
import LabRenderer
import LabRendererUI
import SwiftUI

/// S5 gallery: every widget in Samples/catalog-v1.json drawn by the renderer,
/// a hand-written CPU widget for comparison, the validation report, and the
/// actions the widgets would send to the Mac.
@main
struct LabGalleryApp: App {
    var body: some Scene {
        WindowGroup { GalleryView() }
    }
}

struct GalleryView: View {
    @State private var source = DemoDataSource()
    @State private var macOffersMute = true
    private let catalog: Data? = try? SampleCatalogs.v1

    private var report: CatalogReport {
        guard let catalog else { return CatalogReport(widgets: [], catalogError: "sample catalog missing from the bundle") }
        return CatalogLoader.load(catalog, rendererLevel: 1, availableOperations: source.available)
    }

    var body: some View {
        let report = self.report
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    section("Hand-written vs. from JSON", id: "compare") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16, alignment: .top)], spacing: 16) {
                            HandWrittenCPU(source: source)
                            if let cpu = report.widgets.first(where: { $0.id == "cpu.gauge" }) {
                                WidgetCard(widget: cpu, source: source)
                                    .overlay(alignment: .topTrailing) { tag("JSON") }
                            }
                        }
                    }
                    section("Widgets from the catalog (renderer level 1)", id: "widgets") {
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle("Mac offers Mute", isOn: $macOffersMute)
                                .onChange(of: macOffersMute) { _, offered in
                                    if offered { source.available.insert("audio.setMute") } else { source.available.remove("audio.setMute") }
                                }
                            Text(macOffersMute
                                 ? "The Mac offers audio.setMute, so the Mute switch in Media works."
                                 : "The Mac doesn't offer audio.setMute: the Mute switch in Media is disabled.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding()
                        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 16))
                        if let error = report.catalogError {
                            Label(error, systemImage: "xmark.octagon").foregroundStyle(.red)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16, alignment: .top)], spacing: 16) {
                            ForEach(report.widgets) { WidgetCard(widget: $0, source: source) }
                        }
                    }
                    section("Validation report", id: "report") {
                        ForEach(report.widgets) { widget in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(widget.id): \(describe(widget.status))").font(.callout.monospaced())
                                ForEach(widget.warnings, id: \.self) { Text("⚠︎ \($0)").font(.caption).foregroundStyle(.orange) }
                            }
                        }
                    }
                    section("Actions the widgets sent", id: "actions") {
                        if source.actionLog.isEmpty {
                            Text("Tap a media button, move the volume slider or flip Mute.").foregroundStyle(.secondary)
                        }
                        ForEach(Array(source.actionLog.prefix(20).enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption.monospaced())
                        }
                    }
                }
                .padding()
            }
            .onAppear {
                // Screenshot aid: launch with `-scrollTo <section>` (compare, widgets, report, actions).
                if let target = UserDefaults.standard.string(forKey: "scrollTo") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo(target, anchor: .top) }
                }
            }
            }
            .navigationTitle("S5 Renderer")
            // The newest action, always visible: no need to scroll to the log.
            .safeAreaInset(edge: .bottom) {
                if let last = source.actionLog.first {
                    Label(last, systemImage: "paperplane")
                        .font(.footnote.monospaced())
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.regularMaterial)
                        .accessibilityLabel("Last action: \(last)")
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, id: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
            content()
        }
        .id(id)
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
            .background(.tint.opacity(0.2), in: Capsule()).padding(8)
    }

    private func describe(_ status: WidgetStatus) -> String {
        switch status {
        case .ready: "ready"
        case .fallback: "fallback (needs a newer renderer)"
        case let .needsUpdate(level): "needs renderer level \(level)"
        case let .rejected(reason): "rejected: \(reason)"
        }
    }
}

/// The same CPU widget written directly in SwiftUI, to compare look and feel.
struct HandWrittenCPU: View {
    let source: DemoDataSource

    var body: some View {
        let sample = source.sample(for: "cpu.total")
        let value = sample?.value ?? 0
        let color: Color = value >= 90 ? .red : value >= 70 ? .orange : .green
        VStack(alignment: .leading, spacing: 6) {
            Text("CPU").font(.headline)
            Gauge(value: value, in: 0...100) {
                Text("CPU load")
            } currentValueLabel: {
                Text((value / 100).formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .tint(color)
            .scaleEffect(1.3)
            .frame(width: 84, height: 84)
            Chart(Array((sample?.history ?? []).suffix(60).enumerated()), id: \.offset) { index, v in
                LineMark(x: .value("Time", index), y: .value("CPU", v))
            }
            .chartXAxis(.hidden)
            .chartYScale(domain: 0...100)
            .frame(height: 90)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .topTrailing) {
            Text("Hand-written").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                .background(.gray.opacity(0.2), in: Capsule()).padding(8)
        }
    }
}
