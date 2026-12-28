// swift-tools-version: 6.0
// The design system both apps share: tokens, app colours and glass buttons.
// Allowed dependencies: docs/03-High-Level-Design.md section 3.4.
import PackageDescription

let package = Package(
    name: "BridgeDesign",
    defaultLocalization: "en",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "BridgeDesign", targets: ["BridgeDesign"]),
    ],
    targets: [
        .target(name: "BridgeDesign", resources: [.process("Resources")]),
        .testTarget(name: "BridgeDesignTests", dependencies: ["BridgeDesign"]),
    ],
    swiftLanguageModes: [.v6]
)
