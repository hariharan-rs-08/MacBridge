    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "CompanionStore",
        platforms: [.macOS(.v15), .iOS(.v18)],
        products: [
            .library(name: "CompanionStore", targets: ["CompanionStore"]),
        ],
        dependencies: [
    .package(path: "../BridgeProtocol"),
    .package(path: "../BridgeCore"),
],
        targets: [
            .target(
                name: "CompanionStore",
                dependencies: [
            .product(name: "BridgeProtocol", package: "BridgeProtocol"),
            .product(name: "BridgeCore", package: "BridgeCore"),
        ]
            ),
            .testTarget(
                name: "CompanionStoreTests",
                dependencies: ["CompanionStore"]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
