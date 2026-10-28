// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "CanopyDeck",
    defaultLocalization: "zh-Hans",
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
            name: "CanopyToolWire",
            targets: ["CanopyToolWire"]
        ),
        .executable(name: "CanopySysPulse", targets: ["CanopySysPulse"]),
        .executable(name: "CanopyOpenInTerminal", targets: ["CanopyOpenInTerminal"]),
        .executable(name: "CanopyClipboard", targets: ["CanopyClipboard"]),
        .executable(name: "CanopyAirDrop", targets: ["CanopyAirDrop"]),
        .executable(name: "CanopyMCP", targets: ["CanopyMCP"])
    ],
    dependencies: [],
    targets: [
        .target(
            name: "CanopyToolWire",
            path: "Sources/CanopyToolWire"
        ),
        .executableTarget(
            name: "CanopySysPulse",
            dependencies: ["CanopyToolWire"],
            path: "Sources/Tools/SysPulse",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "CanopyOpenInTerminal",
            dependencies: ["CanopyToolWire"],
            path: "Sources/Tools/OpenInTerminal",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "CanopyClipboard",
            dependencies: ["CanopyToolWire"],
            path: "Sources/Tools/Clipboard",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "CanopyAirDrop",
            dependencies: ["CanopyToolWire"],
            path: "Sources/Tools/AirDrop",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "CanopyMCP",
            dependencies: ["CanopyToolWire"],
            path: "Sources/Tools/MCP",
            resources: [.process("Resources")]
        ),
        .target(
            name: "CanopyDeckKit",
            dependencies: ["CanopyToolWire"],
            path: "Sources/CanopyDeckKit",
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("WebKit")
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
            dependencies: ["CanopyDeckKit", "CanopyToolWire"],
            path: "Tests/CanopyDeckTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
