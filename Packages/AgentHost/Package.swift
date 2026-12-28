// swift-tools-version: 6.0
// Agent only: the Mac app's controller (agent life cycle, pairing window,
// approvals, devices), kept out of the app target so it can be tested.
// Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "AgentHost",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AgentHost", targets: ["AgentHost"]),
    ],
    dependencies: [
        .package(path: "../BridgeProtocol"),
        .package(path: "../BridgeCore"),
        .package(path: "../BridgeSecurity"),
        .package(path: "../AgentRuntime"),
        .package(path: "../AgentStore"),
        .package(path: "../AgentServer"),
        .package(path: "../BridgeTestSupport"),
    ],
    targets: [
        .target(
            name: "AgentHost",
            dependencies: [
                .product(name: "BridgeProtocol", package: "BridgeProtocol"),
                .product(name: "BridgeCore", package: "BridgeCore"),
                .product(name: "BridgeSecurity", package: "BridgeSecurity"),
                .product(name: "AgentRuntime", package: "AgentRuntime"),
                .product(name: "AgentStore", package: "AgentStore"),
                .product(name: "AgentServer", package: "AgentServer"),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "AgentHostTests",
            dependencies: [
                "AgentHost",
                .product(name: "BridgeTestSupport", package: "BridgeTestSupport"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
