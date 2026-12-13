// swift-tools-version: 6.0
// Spike S4: active user, locked screen and sleep signals (docs 4.17, risks R-30, R-32).
// Throwaway code; not part of the product.
import PackageDescription

let package = Package(
    name: "S4SessionState",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "sessionwatch"),
    ],
    swiftLanguageModes: [.v6]
)
