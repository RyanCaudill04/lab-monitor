// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PiMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "PiMonitor",
            path: "Sources/PiMonitor",
            resources: [.copy("Resources/collector.py")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "PiMonitorTests",
            dependencies: ["PiMonitor"],
            path: "Tests/PiMonitorTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
