    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "AgentRuntime",
        platforms: [.macOS(.v15)],
        products: [
            .library(name: "AgentRuntime", targets: ["AgentRuntime"]),
        ],
        dependencies: [
    .package(path: "../BridgeProtocol"),
    .package(path: "../BridgeCore"),
    .package(path: "../BridgeTestSupport"),
],
        targets: [
            .target(
                name: "AgentRuntime",
                dependencies: [
            .product(name: "BridgeProtocol", package: "BridgeProtocol"),
            .product(name: "BridgeCore", package: "BridgeCore"),
        ]
            ),
            .testTarget(
                name: "AgentRuntimeTests",
                dependencies: ["AgentRuntime", .product(name: "BridgeTestSupport", package: "BridgeTestSupport")]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
