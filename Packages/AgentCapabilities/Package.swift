// swift-tools-version: 6.0
// Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "AgentCapabilities",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AgentCapabilities", targets: ["AgentCapabilities"]),
    ],
    dependencies: [
        .package(path: "../BridgeProtocol"),
        .package(path: "../BridgeCore"),
        .package(path: "../AgentRuntime"),
        .package(path: "../BridgeTestSupport"),
    ],
    targets: [
        .target(
            name: "AgentCapabilities",
            dependencies: [
                .product(name: "BridgeProtocol", package: "BridgeProtocol"),
                .product(name: "BridgeCore", package: "BridgeCore"),
                .product(name: "AgentRuntime", package: "AgentRuntime"),
            ]
        ),
        .testTarget(
            name: "AgentCapabilitiesTests",
            dependencies: [
                "AgentCapabilities",
                .product(name: "BridgeTestSupport", package: "BridgeTestSupport"),
            ],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
