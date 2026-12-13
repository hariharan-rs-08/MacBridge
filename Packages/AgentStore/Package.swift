// swift-tools-version: 6.0
// Generated skeleton. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "AgentStore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "AgentStore", targets: ["AgentStore"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "AgentStore",
            dependencies: []
        ),
        .testTarget(
            name: "AgentStoreTests",
            dependencies: ["AgentStore"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
