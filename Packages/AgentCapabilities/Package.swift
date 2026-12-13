    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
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
                dependencies: ["AgentCapabilities"]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
