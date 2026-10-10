// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenInTerminal",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "OpenInTerminal", path: "Sources")
    ]
)
