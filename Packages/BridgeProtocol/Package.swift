// swift-tools-version: 6.0
// Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "BridgeProtocol",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "BridgeProtocol", targets: ["BridgeProtocol"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "BridgeProtocol",
            dependencies: []
        ),
        .testTarget(
            name: "BridgeProtocolTests",
            dependencies: ["BridgeProtocol"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
