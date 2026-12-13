// swift-tools-version: 6.0
// Spike S5: renderer level 1 for agent-defined widgets (ADR-020, docs 4.14, risk R-26).
// RendererModel is meant to move into BridgeProtocol, RendererUI into CompanionRenderer.
import PackageDescription

let package = Package(
    name: "S5Renderer",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "RendererModel", targets: ["RendererModel"]),
        .library(name: "RendererUI", targets: ["RendererUI"]),
    ],
    targets: [
        .target(name: "RendererModel", resources: [.copy("Samples")]),
        .target(name: "RendererUI", dependencies: ["RendererModel"]),
        .testTarget(name: "RendererModelTests", dependencies: ["RendererModel"]),
    ],
    swiftLanguageModes: [.v6]
)
