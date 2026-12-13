// swift-tools-version: 6.0
// Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "AgentMonitoring",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AgentMonitoring", targets: ["AgentMonitoring"]),
    ],
    dependencies: [
        .package(path: "../BridgeProtocol"),
        .package(path: "../BridgeCore"),
        .package(path: "../AgentRuntime"),
        .package(path: "../BridgeTestSupport"),
    ],
    targets: [
        .target(
            name: "AgentMonitoring",
            dependencies: [
                .product(name: "BridgeProtocol", package: "BridgeProtocol"),
                .product(name: "BridgeCore", package: "BridgeCore"),
                .product(name: "AgentRuntime", package: "AgentRuntime"),
            ]
        ),
        .testTarget(
            name: "AgentMonitoringTests",
            dependencies: [
                "AgentMonitoring",
                .product(name: "BridgeTestSupport", package: "BridgeTestSupport"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
