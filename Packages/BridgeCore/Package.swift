    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "BridgeCore",
        platforms: [.macOS(.v15), .iOS(.v18)],
        products: [
            .library(name: "BridgeCore", targets: ["BridgeCore"]),
        ],
        dependencies: [
    .package(path: "../BridgeProtocol"),
],
        targets: [
            .target(
                name: "BridgeCore",
                dependencies: [
            .product(name: "BridgeProtocol", package: "BridgeProtocol"),
        ]
            ),
            .testTarget(
                name: "BridgeCoreTests",
                dependencies: ["BridgeCore"]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
