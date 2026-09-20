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
        )
    ],
    dependencies: [],
    targets: [
        .target(
            name: "CanopyDeckKit",
            dependencies: [],
            path: "Sources/CanopyDeckKit",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "CanopyDeck",
            dependencies: ["CanopyDeckKit"],
            path: "Sources/CanopyDeck",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "CanopyDeckTests",
            dependencies: ["CanopyDeckKit"],
            path: "Tests/CanopyDeckTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
