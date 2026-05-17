// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HardwareMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "HardwareMonitor",
            path: "Sources/HardwareMonitor"
        )
    ]
)
