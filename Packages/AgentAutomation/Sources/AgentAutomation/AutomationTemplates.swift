import BridgeProtocol
import Foundation

/// The examples of New Automation ("Start from an example. You can change
/// it later."), from the design prototype. Each one is a complete
/// automation the engine validates and runs like any other; the device
/// that creates one owns it, and its steps still need that device's grants
/// (and, when it runs on its own, the unattended grants, docs 6.8).
///
/// Left out on purpose: "Lock when I leave" (When this device is out of
/// range). The Mac has no trigger for a device leaving and no Lock Screen
/// operation, so it can't be offered honestly yet.
public enum AutomationTemplates {
    public struct Template: Sendable {
        public let summary: AutomationTemplate
        /// The automation it creates (a new ID each time; the owner is set when saved).
        public let make: @Sendable () -> Automation
    }

    public static let all: [Template] = [
        Template(
            summary: AutomationTemplate(id: "quiet-evening", name: "Quiet evening", summary: "Every day at 21:00",
                                        symbol: "moon", isAutomatic: true),
            make: {
                Automation(name: "Quiet evening", enabled: true, owner: Automation.localOwner,
                           trigger: .schedule(time: "21:00", weekdays: []),
                           steps: [AutomationStep(op: .audioSetVolume, params: ["value": .number(20)])])
            }),
        Template(
            summary: AutomationTemplate(id: "battery-full", name: "Battery is full", summary: "When charging reaches 100%",
                                        symbol: "battery.100percent.bolt", isAutomatic: true),
            make: {
                // Fires when the level crosses above 99 (checked every 30 s).
                Automation(name: "Battery is full", enabled: true, owner: Automation.localOwner,
                           trigger: .metricAbove(metric: "power.battery", value: 99),
                           steps: [AutomationStep(op: .notificationsPost, params: ["title": .string("Battery is full"),
                                                                                    "body": .string("You can unplug the charger.")])])
            }),
        Template(
            summary: AutomationTemplate(id: "presentation-mode", name: "Presentation mode", summary: "Runs when you tap Run",
                                        symbol: "desktopcomputer", isAutomatic: false),
            make: {
                Automation(name: "Presentation mode", enabled: true, owner: Automation.localOwner, trigger: .manual,
                           steps: [AutomationStep(op: .audioSetMute, params: ["muted": .bool(true)])])
            }),
    ]

    public static var list: [AutomationTemplate] { all.map(\.summary) }

    public static func template(_ id: String) -> Template? { all.first { $0.summary.id == id } }
}
