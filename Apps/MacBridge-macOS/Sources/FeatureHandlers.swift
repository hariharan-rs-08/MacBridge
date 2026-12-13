import AgentCapabilities
import AgentCatalog
import AgentHost
import AgentMonitoring
import AgentRuntime
import AgentStore
import BridgeProtocol

/// Registers the feature packages' handlers with the router (docs 3.4).
/// Each phase adds its handlers here.
enum FeatureHandlers {
    @MainActor
    static func register(with controller: AgentController, controls settings: ControlSettingsStore, developer: DeveloperSettingsStore) {
        controller.register(MetricsHub())
        let state = StateHub()
        let controls = ControlsHandler(controls: MacSystemControls(), settings: { await MainActor.run { settings.settings } })
        settings.onChange = { Task { await controls.settingsChanged() } }
        controller.register(controls)
        let developerHandler = DeveloperHandler(settings: { await MainActor.run { developer.settings } })
        developer.onChange = { Task { await developerHandler.settingsChanged() } }
        controller.register(developerHandler)
        Task {
            await state.add(controls)
            await state.add(developerHandler)
        }
        controller.register(state)
        if let catalog = try? CatalogHandler(widgets: MonitoringWidgets.all + ControlWidgets.all + DeveloperWidgets.all) {
            controller.register(catalog)
        }
        controller.register(DashboardsHandler(folder: AgentPaths.applicationSupport, signer: KeychainStoreKey()) {
            [WidgetCatalog.firstDashboard(monitoring: MonitoringWidgets.all, controls: ControlWidgets.all)]
        })
    }
}
