import AgentCatalog
import AgentHost
import AgentMonitoring

/// Registers the feature packages' handlers with the router (docs 3.4).
/// Each phase adds its handlers here.
enum FeatureHandlers {
    @MainActor
    static func register(with controller: AgentController) {
        controller.register(MetricsHub())
        if let catalog = try? CatalogHandler(widgets: MonitoringWidgets.all) {
            controller.register(catalog)
        }
    }
}
