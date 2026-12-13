// swift-tools-version: 6.0
// Spike S1: mutual TLS with self-signed P-256 identities and SPKI pinning
// (docs/adr/ADR-013, risk R-20). Throwaway code; not part of the product.
import PackageDescription

let package = Package(
    name: "S1MutualTLS",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "MutualTLSKit", targets: ["MutualTLSKit"]),
        .executable(name: "mtls", targets: ["mtls"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-certificates.git", exact: "1.22.0"),
    ],
    targets: [
        .target(
            name: "MutualTLSKit",
            dependencies: [.product(name: "X509", package: "swift-certificates")]
        ),
        .executableTarget(name: "mtls", dependencies: ["MutualTLSKit"]),
    ],
    swiftLanguageModes: [.v6]
)
