    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "AgentCatalog",
        platforms: [.macOS(.v15)],
        products: [
            .library(name: "AgentCatalog", targets: ["AgentCatalog"]),
        ],
        dependencies: [
    .package(path: "../BridgeProtocol"),
    .package(path: "../BridgeCore"),
    .package(path: "../AgentRuntime"),
    .package(path: "../AgentStore"),
    .package(path: "../BridgeTestSupport"),
],
        targets: [
            .target(
                name: "AgentCatalog",
                dependencies: [
            .product(name: "BridgeProtocol", package: "BridgeProtocol"),
            .product(name: "BridgeCore", package: "BridgeCore"),
            .product(name: "AgentRuntime", package: "AgentRuntime"),
            .product(name: "AgentStore", package: "AgentStore"),
        ]
            ),
            .testTarget(
                name: "AgentCatalogTests",
                dependencies: ["AgentCatalog", .product(name: "BridgeTestSupport", package: "BridgeTestSupport")],
                resources: [.copy("Fixtures")]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
