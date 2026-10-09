// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenInTerminal",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "OpenInTerminal",
            dependencies: [
                .product(name: "CanopyPluginSPI", package: "CanopyDeck")
            ],
            path: "Sources"
        )
    ]
)
