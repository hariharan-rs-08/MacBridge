import AgentHost

/// Registers the feature packages' handlers with the router (docs 3.4).
/// Each phase adds its handlers here.
enum FeatureHandlers {
    @MainActor
    static func register(with controller: AgentController) {
    }
}
