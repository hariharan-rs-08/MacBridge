// swift-tools-version: 6.0
// Companion only. Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "CompanionSession",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "CompanionSession", targets: ["CompanionSession"]),
    ],
    dependencies: [
        .package(path: "../BridgeProtocol"),
        .package(path: "../BridgeCore"),
        .package(path: "../BridgeSecurity"),
        .package(path: "../BridgeTransport"),
        .package(path: "../BridgeTestSupport"),
    ],
    targets: [
        .target(
            name: "CompanionSession",
            dependencies: [
                .product(name: "BridgeProtocol", package: "BridgeProtocol"),
                .product(name: "BridgeCore", package: "BridgeCore"),
                .product(name: "BridgeSecurity", package: "BridgeSecurity"),
                .product(name: "BridgeTransport", package: "BridgeTransport"),
            ]
        ),
        .testTarget(
            name: "CompanionSessionTests",
            dependencies: [
                "CompanionSession",
                .product(name: "BridgeTestSupport", package: "BridgeTestSupport"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
