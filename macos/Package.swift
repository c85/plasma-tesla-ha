// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TeslaStatus",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "TeslaStatus", path: "Sources/TeslaStatus"),
        .testTarget(name: "TeslaStatusTests", dependencies: ["TeslaStatus"], path: "Tests/TeslaStatusTests"),
    ]
)
