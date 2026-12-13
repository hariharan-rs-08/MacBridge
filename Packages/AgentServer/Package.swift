// swift-tools-version: 6.0
// Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "AgentServer",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AgentServer", targets: ["AgentServer"]),
    ],
    dependencies: [
        .package(path: "../BridgeProtocol"),
        .package(path: "../BridgeCore"),
        .package(path: "../BridgeSecurity"),
        .package(path: "../BridgeTransport"),
        .package(path: "../BridgeDiscovery"),
        .package(path: "../AgentRuntime"),
        .package(path: "../AgentStore"),
        .package(path: "../BridgeTestSupport"),
    ],
    targets: [
        .target(
            name: "AgentServer",
            dependencies: [
                .product(name: "BridgeProtocol", package: "BridgeProtocol"),
                .product(name: "BridgeCore", package: "BridgeCore"),
                .product(name: "BridgeSecurity", package: "BridgeSecurity"),
                .product(name: "BridgeTransport", package: "BridgeTransport"),
                .product(name: "BridgeDiscovery", package: "BridgeDiscovery"),
                .product(name: "AgentRuntime", package: "AgentRuntime"),
                .product(name: "AgentStore", package: "AgentStore"),
            ]
        ),
        .testTarget(
            name: "AgentServerTests",
            dependencies: [
                "AgentServer",
                .product(name: "AgentRuntime", package: "AgentRuntime"),
                .product(name: "BridgeTestSupport", package: "BridgeTestSupport"),
            ],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
