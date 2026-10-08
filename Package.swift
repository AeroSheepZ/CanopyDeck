// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "CanopyDeck",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "CanopyDeck",
            targets: ["CanopyDeck"]
        ),
        .library(
            name: "CanopyDeckKit",
            targets: ["CanopyDeckKit"]
        ),
        .library(
            name: "CanopyPluginSPI",
            targets: ["CanopyPluginSPI"]
        )
    ],
    dependencies: [],
    targets: [
        .target(
            name: "CanopyPluginSPI",
            dependencies: [],
            path: "Sources/CanopyPluginSPI"
        ),
        .target(
            name: "CanopyDeckKit",
            dependencies: ["CanopyPluginSPI"],
            path: "Sources/CanopyDeckKit",
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("Carbon")
            ]
        ),
        .executableTarget(
            name: "CanopyDeck",
            dependencies: ["CanopyDeckKit"],
            path: "Sources/CanopyDeck",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "CanopyDeckTests",
            dependencies: ["CanopyDeckKit", "CanopyPluginSPI"],
            path: "Tests/CanopyDeckTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
