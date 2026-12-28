// swift-tools-version: 6.0
// Companion only: the iPhone/iPad app's controller (pairing, connection
// screens, discovery), kept out of the app target so it can be tested.
// Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "CompanionHost",
    defaultLocalization: "en",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "CompanionHost", targets: ["CompanionHost"]),
    ],
    dependencies: [
        .package(path: "../BridgeProtocol"),
        .package(path: "../BridgeCore"),
        .package(path: "../BridgeSecurity"),
        .package(path: "../BridgeDiscovery"),
        .package(path: "../CompanionSession"),
        .package(path: "../CompanionRenderer"),
        .package(path: "../CompanionStore"),
        .package(path: "../BridgeTestSupport"),
    ],
    targets: [
        .target(
            name: "CompanionHost",
            dependencies: [
                .product(name: "BridgeProtocol", package: "BridgeProtocol"),
                .product(name: "BridgeCore", package: "BridgeCore"),
                .product(name: "BridgeSecurity", package: "BridgeSecurity"),
                .product(name: "BridgeDiscovery", package: "BridgeDiscovery"),
                .product(name: "CompanionSession", package: "CompanionSession"),
                .product(name: "CompanionRenderer", package: "CompanionRenderer"),
                .product(name: "CompanionStore", package: "CompanionStore"),
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "CompanionHostTests",
            dependencies: [
                "CompanionHost",
                .product(name: "BridgeTestSupport", package: "BridgeTestSupport"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
