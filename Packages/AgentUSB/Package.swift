    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "AgentUSB",
        platforms: [.macOS(.v15)],
        products: [
            .library(name: "AgentUSB", targets: ["AgentUSB"]),
        ],
        dependencies: [
    .package(path: "../BridgeSecurity"),
],
        targets: [
            .target(
                name: "AgentUSB",
                dependencies: [
            .product(name: "BridgeSecurity", package: "BridgeSecurity"),
        ]
            ),
            .testTarget(
                name: "AgentUSBTests",
                dependencies: ["AgentUSB"]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
