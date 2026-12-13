import AgentCapabilities
import AgentCatalog
import AgentHost
import AgentMonitoring
import AgentStore
import BridgeProtocol

/// Registers the feature packages' handlers with the router (docs 3.4).
/// Each phase adds its handlers here.
enum FeatureHandlers {
    @MainActor
    static func register(with controller: AgentController, controls settings: ControlSettingsStore) {
        controller.register(MetricsHub())
        let controls = ControlsHandler(controls: MacSystemControls(), settings: { await MainActor.run { settings.settings } })
        settings.onChange = { Task { await controls.settingsChanged() } }
        controller.register(controls)
        if let catalog = try? CatalogHandler(widgets: MonitoringWidgets.all + ControlWidgets.all) {
            controller.register(catalog)
        }
        controller.register(DashboardsHandler(folder: AgentPaths.applicationSupport, signer: KeychainStoreKey()) {
            [WidgetCatalog.firstDashboard(monitoring: MonitoringWidgets.all, controls: ControlWidgets.all)]
        })
    }
}
