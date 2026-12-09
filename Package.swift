// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LabMonitor",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Terminal emulator for the built-in SSH screen (MIT licence).
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0"),
    ],
    targets: [
        .executableTarget(
            name: "LabMonitor",
            dependencies: ["SwiftTerm"],
            path: "Sources/LabMonitor",
            resources: [.copy("Resources/collector.py"), .copy("Resources/installer.py"), .copy("Resources/recorder.py")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "LabMonitorTests",
            dependencies: ["LabMonitor"],
            path: "Tests/LabMonitorTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
