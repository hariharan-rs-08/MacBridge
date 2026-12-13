// swift-tools-version: 6.0
// Spike S6: metric sources and their accuracy (docs 4.8, FR-05, risks R-02, R-19).
// Throwaway code; the samplers are meant to move into AgentMonitoring.
import PackageDescription

let package = Package(
    name: "S6Metrics",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "metricsprobe"),
    ],
    swiftLanguageModes: [.v6]
)
