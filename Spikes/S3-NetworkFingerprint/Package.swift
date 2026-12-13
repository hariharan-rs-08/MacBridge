// swift-tools-version: 6.0
// Spike S3: recognise a network by its router (ADR-019, risk R-28).
// Throwaway code; not part of the product.
import PackageDescription

let package = Package(
    name: "S3NetworkFingerprint",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "netfp"),
    ],
    swiftLanguageModes: [.v6]
)
