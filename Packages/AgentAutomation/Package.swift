    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "AgentAutomation",
        platforms: [.macOS(.v15)],
        products: [
            .library(name: "AgentAutomation", targets: ["AgentAutomation"]),
        ],
        dependencies: [
    .package(path: "../BridgeProtocol"),
    .package(path: "../BridgeCore"),
    .package(path: "../AgentRuntime"),
    .package(path: "../BridgeTestSupport"),
],
        targets: [
            .target(
                name: "AgentAutomation",
                dependencies: [
            .product(name: "BridgeProtocol", package: "BridgeProtocol"),
            .product(name: "BridgeCore", package: "BridgeCore"),
            .product(name: "AgentRuntime", package: "AgentRuntime"),
        ]
            ),
            .testTarget(
                name: "AgentAutomationTests",
                dependencies: ["AgentAutomation", .product(name: "BridgeTestSupport", package: "BridgeTestSupport")]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
