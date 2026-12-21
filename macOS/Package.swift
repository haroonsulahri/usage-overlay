// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "UsageOverlay",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "Limits"),
        .executableTarget(name: "Overlay", dependencies: ["Limits"]),
        .executableTarget(name: "LimitsTests", dependencies: ["Limits"], path: "Tests/LimitsTests")
    ]
)
