// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SysPulse",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "SysPulse",
            dependencies: [
                .product(name: "CanopyPluginSPI", package: "CanopyDeck")
            ],
            path: "Sources"
        )
    ]
)
