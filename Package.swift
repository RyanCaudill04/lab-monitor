// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PiMonitor",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Terminal emulator for the built-in SSH screen (MIT licence).
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0"),
    ],
    targets: [
        .executableTarget(
            name: "PiMonitor",
            dependencies: ["SwiftTerm"],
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
