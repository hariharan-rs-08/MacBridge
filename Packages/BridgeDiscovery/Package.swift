// swift-tools-version: 6.0
// Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "BridgeDiscovery",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "BridgeDiscovery", targets: ["BridgeDiscovery"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "BridgeDiscovery",
            dependencies: []
        ),
        .testTarget(
            name: "BridgeDiscoveryTests",
            dependencies: ["BridgeDiscovery"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
