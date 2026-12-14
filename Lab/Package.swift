// swift-tools-version: 6.0
// MacBridgeLab: the Phase 0 spikes S1–S7 in one package (results in Results/).
//   LabTLS         S1  mutual TLS with self-signed P-256 identities and SPKI pins
//   LabRenderer    S5  agent-defined widget models, limits and validation
//   LabRendererUI  S5  SwiftUI views for those widgets
//   mblab          one command-line tool: tls (S1), net (S3), session (S4), metrics (S6), media (S7)
// The apps (S1 pairing, S2 key storage, S5 gallery) are in Apps/project.yml.
// Nothing in the product depends on this package: what proved itself was
// promoted into Packages/.
import PackageDescription

let package = Package(
    name: "MacBridgeLab",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "LabTLS", targets: ["LabTLS"]),
        .library(name: "LabRenderer", targets: ["LabRenderer"]),
        .library(name: "LabRendererUI", targets: ["LabRendererUI"]),
        .executable(name: "mblab", targets: ["mblab"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-certificates.git", exact: "1.22.0"),
    ],
    targets: [
        .target(name: "LabTLS", dependencies: [.product(name: "X509", package: "swift-certificates")]),
        .target(name: "LabRenderer", resources: [.copy("Samples")]),
        .target(name: "LabRendererUI", dependencies: ["LabRenderer"]),
        .executableTarget(name: "mblab", dependencies: ["LabTLS"]),
        .testTarget(name: "LabRendererTests", dependencies: ["LabRenderer"]),
    ],
    swiftLanguageModes: [.v6]
)
