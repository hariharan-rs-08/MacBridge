    // swift-tools-version: 6.0
    // Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
    import PackageDescription

    let package = Package(
        name: "BridgeSecurity",
        platforms: [.macOS(.v15), .iOS(.v18)],
        products: [
            .library(name: "BridgeSecurity", targets: ["BridgeSecurity"]),
        ],
        dependencies: [
    .package(url: "https://github.com/apple/swift-certificates.git", exact: "1.22.0"),
],
        targets: [
            .target(
                name: "BridgeSecurity",
                dependencies: [
            .product(name: "X509", package: "swift-certificates"),
        ]
            ),
            .testTarget(
                name: "BridgeSecurityTests",
                dependencies: ["BridgeSecurity"]
            ),
        ],
        swiftLanguageModes: [.v6]
    )
