// swift-tools-version: 6.0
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
        .executable(name: "CanopyOpenInTerminal", targets: ["CanopyOpenInTerminal"]),
        .executable(name: "CanopyClipboard", targets: ["CanopyClipboard"]),
        .executable(name: "CanopyAirDrop", targets: ["CanopyAirDrop"]),
        .executable(name: "CanopyPorts", targets: ["CanopyPorts"]),
        .executable(name: "CanopyServices", targets: ["CanopyServices"]),
        .executable(name: "CanopyMCP", targets: ["CanopyMCP"]),
        .executable(name: "canopy", targets: ["canopy"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0")
    ],
    targets: [
        .target(
            name: "CanopyToolWire",
            path: "Sources/CanopyToolWire"
        ),
        .target(
            name: "CanopyProcessKit",
            dependencies: ["CanopyToolWire"],
            path: "Sources/CanopyProcessKit"
        ),
        .executableTarget(
            name: "CanopyOpenInTerminal",
            dependencies: ["CanopyToolWire"],
            path: "Sources/Tools/OpenInTerminal",
            resources: [.process("Resources")]
        ),
        .target(
            name: "ClipboardCore",
            dependencies: ["CanopyToolWire"],
            path: "Sources/ClipboardCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "CanopyClipboard",
            dependencies: ["CanopyToolWire", "ClipboardCore"],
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
            name: "CanopyPorts",
            dependencies: ["CanopyToolWire", "CanopyProcessKit"],
            path: "Sources/Tools/Ports",
            resources: [.process("Resources")]
        ),
        .target(
            name: "ServicesCore",
            dependencies: ["CanopyToolWire", "CanopyProcessKit"],
            path: "Sources/ServicesCore"
        ),
        .executableTarget(
            name: "CanopyServices",
            dependencies: ["CanopyToolWire", "CanopyProcessKit", "ServicesCore"],
            path: "Sources/Tools/Services",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "CanopyMCP",
            dependencies: ["CanopyToolWire"],
            path: "Sources/Tools/MCP",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "canopy",
            dependencies: ["CanopyToolWire"],
            path: "Sources/Tools/CLI",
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
            dependencies: [
                "CanopyDeckKit",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/CanopyDeck",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "CanopyDeckTests",
            dependencies: ["CanopyDeckKit", "CanopyToolWire", "CanopyProcessKit", "ClipboardCore", "ServicesCore"],
            path: "Tests/CanopyDeckTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
