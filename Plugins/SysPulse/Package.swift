// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SysPulse",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "SysPulse", path: "Sources")
    ]
)
