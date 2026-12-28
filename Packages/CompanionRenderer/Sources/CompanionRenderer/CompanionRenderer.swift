import BridgeProtocol

/// Native drawing of agent-defined widgets (ADR-020, renderer level 1;
/// promoted from spike S5).
public enum CompanionRendererModule {
    public static let name = "CompanionRenderer"
    /// The renderer level this build draws (docs 4.16). Defined once, in
    /// `ProtocolVersion`, so the hello and the renderer can't disagree.
    public static let rendererLevel = ProtocolVersion.rendererLevel
}
