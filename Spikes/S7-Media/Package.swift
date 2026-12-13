// swift-tools-version: 6.0
// Spike S7: media control (ADR-017). Read-only checks: no events are sent and
// no permission prompt is triggered.
import PackageDescription

let package = Package(
    name: "S7Media",
    platforms: [.macOS(.v15)],
    targets: [.executableTarget(name: "mediaprobe")],
    swiftLanguageModes: [.v6]
)
