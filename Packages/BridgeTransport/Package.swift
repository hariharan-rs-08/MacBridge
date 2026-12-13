    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "BridgeTransport",
        platforms: [.macOS(.v15), .iOS(.v18)],
        products: [
            .library(name: "BridgeTransport", targets: ["BridgeTransport"]),
        ],
        dependencies: [
    .package(path: "../BridgeProtocol"),
    .package(path: "../BridgeSecurity"),
],
        targets: [
            .target(
                name: "BridgeTransport",
                dependencies: [
            .product(name: "BridgeProtocol", package: "BridgeProtocol"),
            .product(name: "BridgeSecurity", package: "BridgeSecurity"),
        ]
            ),
            .testTarget(
                name: "BridgeTransportTests",
                dependencies: ["BridgeTransport"]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
