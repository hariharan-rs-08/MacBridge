import AgentRuntime
import BridgeProtocol
import Foundation
import Testing
@testable import AgentMonitoring

@Suite("Monitoring widgets and per-volume disk metrics")
struct MonitoringWidgetsTests {
    @Test func volumeIDsAreMetricNameSafe() {
        #expect(DiskVolume.id(path: "/", uuid: "ABCD-1234", name: "Macintosh HD") == "boot")
        #expect(DiskVolume.id(path: "/Volumes/Backup", uuid: "6F1C2A3B-0000-4000-8000-ABCDEF012345", name: "Backup")
                == "6f1c2a3b-0000-4000-8000-abcdef012345")
        #expect(DiskVolume.id(path: "/Volumes/My Disk", uuid: nil, name: "My Disk!") == "mydisk")
        #expect(CatalogLoaderProbe.isMetricName("disk.available." + DiskVolume.id(path: "/Volumes/x", uuid: nil, name: "Ünï cødé 2")))
    }

    @Test func capacityValuesPerVolume() {
        let values = SystemMetricReader.capacityValues(DiskCapacity(total: 1000, availableForImportantUsage: 400, availableNow: 300), suffix: ".boot")
        let byID = Dictionary(uniqueKeysWithValues: values.map { ($0.id, $0.value) })
        #expect(byID["disk.total.boot"] == .bytes(1000))
        #expect(byID["disk.available.boot"] == .bytes(400))
        #expect(byID["disk.used.boot"] == .bytes(600))
        #expect(byID["disk.usedPercent.boot"] == .percent(60))
    }

    @Test func volumeChoicesAreRows() async {
        let state = DiskVolumeState(volumes: { [DiskVolume(id: "boot", name: "Macintosh HD", path: "/"), DiskVolume(id: "b1", name: "Backup", path: "/Volumes/Backup")] },
                                    watchMounts: false)
        #expect(state.topics["disk"] == [.metricsRead])
        #expect(await state.values(for: "disk") == ["disk.volumes": .rows([
            ["id": .string("boot"), "label": .string("Macintosh HD")], ["id": .string("b1"), "label": .string("Backup")],
        ])])
    }

    @Test func diskOptions() throws {
        let options = try #require(MonitoringWidgets.disk.options)
        #expect(options.map(\.key) == ["volume", "freeFirst", "warnBelow"])
        #expect(options[0].kind == .picker && options[0].defaultValue == .string("boot") && options[0].choicesFrom == .state("disk.volumes"))
        #expect(options[1].kind == .toggle && options[1].defaultValue == .bool(false) && options[1].title == "Show free space first")
        #expect(options[2].kind == .slider && options[2].range == [10e9, 200e9] && options[2].step == 10e9 && options[2].format == .bytes)
        #expect(options[2].sentence == "Warn when free space is under {value}")
        // The threshold reads the slider; both are in bytes.
        let threshold = Threshold(below: 50e9, level: .warning, configKey: "warnBelow")
        #expect(threshold.matches(40e9) && !threshold.matches(60e9) && threshold.matches(90e9, bound: 100e9))
        #expect("disk.available.$config.volume".substitutingConfig(MonitoringWidgets.disk.resolvedConfiguration([:])) == "disk.available.boot")
    }

    @Test func widgetsCarryTheirMetadataAndValidate() throws {
        // Decision log "Large cards" (2026-12-26).
        let sizes: [String: [WidgetSize]] = [
            "cpu.overview": [.medium, .large], "memory.overview": [.medium], "network.overview": [.small, .medium, .large],
            "disk.overview": [.small, .medium], "power.overview": [.small, .medium],
        ]
        for widget in MonitoringWidgets.all {
            #expect(widget.summary?.isEmpty == false && widget.symbol?.isEmpty == false, "\(widget.id)")
            #expect(widget.offeredSizes == sizes[widget.id], "\(widget.id)")
            #expect(Set(widget.layouts?.keys.map { $0 } ?? []) == Set(widget.offeredSizes.map(\.rawValue)), "\(widget.id)")
        }
        let data = try JSONEncoder().encode(WidgetCatalog(catalogVersion: 1, widgets: MonitoringWidgets.all))
        let report = CatalogLoader.load(data, rendererLevel: ProtocolVersion.rendererLevel)
        #expect(report.catalogError == nil)
        for widget in report.widgets {
            guard case .ready = widget.status else { Issue.record("\(widget.id): \(widget.status)"); continue }
            // Disk's layouts name metrics with "$config.volume" (substituted on the iPhone).
            #expect(!widget.warnings.contains { $0.contains("ignored") }, "\(widget.id): \(widget.warnings)")
        }
        // Older companions draw every widget too: its root, or its fallback
        // when it needs a newer renderer.
        for level in 1..<ProtocolVersion.rendererLevel {
            #expect(CatalogLoader.load(data, rendererLevel: level).widgets.allSatisfy { $0.node(for: .medium) != nil }, "level \(level)")
        }
    }
}

/// The renderer's identifier rule for metric names (WidgetValidation).
enum CatalogLoaderProbe {
    static func isMetricName(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || "._-".contains($0) }
    }
}

@Suite("Battery wording (WBattery)")
struct BatteryDetailTests {
    @Test func theLineUnderTheStateNeverShowsADash() {
        let ac = "AC Power", battery = "Battery Power"
        #expect(SystemMetricReader.batteryDetail(BatteryReading(percent: 82, charging: true, source: ac, minutesToFull: 48)) == "48 min until full")
        #expect(SystemMetricReader.batteryDetail(BatteryReading(percent: 82, charging: true, source: ac)) == "Calculating time to full…")
        #expect(SystemMetricReader.batteryDetail(BatteryReading(percent: 60, charging: false, source: battery, minutesToEmpty: 190)) == "3 h 10 min left")
        #expect(SystemMetricReader.batteryDetail(BatteryReading(percent: 100, charging: false, source: ac, charged: true)) == "On power adapter")
        #expect(SystemMetricReader.batteryDetail(BatteryReading(percent: 80, charging: false, source: ac)) == "Not charging")
        #expect(SystemMetricReader.duration(60) == "1 h")
    }

    @Test func smallBatteryHasNoTimeRows() throws {
        let small = try #require(MonitoringWidgets.power.layouts?["small"])
        let json = String(decoding: try JSONEncoder().encode(small), as: UTF8.self)
        #expect(json.contains("power.statusDetailCompact") && !json.contains("power.timeToFull"))
    }
}
