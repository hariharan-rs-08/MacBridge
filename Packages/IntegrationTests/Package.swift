// swift-tools-version: 6.0
// End-to-end tests only: the agent and the companion in one process over real
// TLS on loopback. The only place Agent* and Companion* code meet.
import PackageDescription

let package = Package(
    name: "IntegrationTests",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../BridgeProtocol"),
        .package(path: "../BridgeCore"),
        .package(path: "../BridgeSecurity"),
        .package(path: "../BridgeTransport"),
        .package(path: "../BridgeDiscovery"),
        .package(path: "../BridgeTestSupport"),
        .package(path: "../AgentRuntime"),
        .package(path: "../AgentServer"),
        .package(path: "../AgentHost"),
        .package(path: "../AgentStore"),
        .package(path: "../CompanionSession"),
        .package(path: "../CompanionHost"),
        .package(path: "../CompanionRenderer"),
        .package(path: "../CompanionStore"),
        .package(path: "../AgentMonitoring"),
        .package(path: "../AgentCatalog"),
        .package(path: "../AgentCapabilities"),
        .package(path: "../AgentAutomation"),
        .package(path: "../AgentUSB"),
    ],
    targets: [
        .testTarget(
            name: "IntegrationTests",
            dependencies: [
                .product(name: "BridgeProtocol", package: "BridgeProtocol"),
                .product(name: "BridgeCore", package: "BridgeCore"),
                .product(name: "BridgeSecurity", package: "BridgeSecurity"),
                .product(name: "BridgeTransport", package: "BridgeTransport"),
                .product(name: "BridgeDiscovery", package: "BridgeDiscovery"),
                .product(name: "BridgeTestSupport", package: "BridgeTestSupport"),
                .product(name: "AgentRuntime", package: "AgentRuntime"),
                .product(name: "AgentServer", package: "AgentServer"),
                .product(name: "AgentHost", package: "AgentHost"),
                .product(name: "AgentStore", package: "AgentStore"),
                .product(name: "CompanionSession", package: "CompanionSession"),
                .product(name: "CompanionHost", package: "CompanionHost"),
                .product(name: "CompanionRenderer", package: "CompanionRenderer"),
                .product(name: "CompanionStore", package: "CompanionStore"),
                .product(name: "AgentMonitoring", package: "AgentMonitoring"),
                .product(name: "AgentCatalog", package: "AgentCatalog"),
                .product(name: "AgentCapabilities", package: "AgentCapabilities"),
                .product(name: "AgentAutomation", package: "AgentAutomation"),
                .product(name: "AgentUSB", package: "AgentUSB"),
            ],
            resources: [.copy("Compatibility")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
