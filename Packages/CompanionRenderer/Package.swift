    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "CompanionRenderer",
        platforms: [.macOS(.v15), .iOS(.v18)],
        products: [
            .library(name: "CompanionRenderer", targets: ["CompanionRenderer"]),
        ],
        dependencies: [
    .package(path: "../BridgeProtocol"),
    .package(path: "../BridgeCore"),
],
        targets: [
            .target(
                name: "CompanionRenderer",
                dependencies: [
            .product(name: "BridgeProtocol", package: "BridgeProtocol"),
            .product(name: "BridgeCore", package: "BridgeCore"),
        ]
            ),
            .testTarget(
                name: "CompanionRendererTests",
                dependencies: ["CompanionRenderer"]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
