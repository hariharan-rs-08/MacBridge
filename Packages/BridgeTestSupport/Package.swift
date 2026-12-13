    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "BridgeTestSupport",
        platforms: [.macOS(.v15), .iOS(.v18)],
        products: [
            .library(name: "BridgeTestSupport", targets: ["BridgeTestSupport"]),
        ],
        dependencies: [
    .package(path: "../BridgeProtocol"),
    .package(path: "../BridgeCore"),
    .package(path: "../BridgeSecurity"),
    .package(path: "../BridgeTransport"),
    .package(path: "../BridgeDiscovery"),
],
        targets: [
            .target(
                name: "BridgeTestSupport",
                dependencies: [
            .product(name: "BridgeProtocol", package: "BridgeProtocol"),
            .product(name: "BridgeCore", package: "BridgeCore"),
            .product(name: "BridgeSecurity", package: "BridgeSecurity"),
            .product(name: "BridgeTransport", package: "BridgeTransport"),
            .product(name: "BridgeDiscovery", package: "BridgeDiscovery"),
        ]
            ),
            .testTarget(
                name: "BridgeTestSupportTests",
                dependencies: ["BridgeTestSupport"]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
