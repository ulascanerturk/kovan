// swift-tools-version:6.2
import PackageDescription

// TerminalEngine abstraction, engine adapters, PTY host and process inspector.
let package = Package(
    name: "KovanTerminal",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KovanTerminal", targets: ["KovanTerminal"]),
        // What Kovan and its simulator helper process share (ADR-0034); the helper links only this.
        .library(name: "KovanSimulatorWire", targets: ["KovanSimulatorWire"]),
    ],
    dependencies: [
        .package(path: "../KovanCore"),
        // The MVP engine (ADR-0002). Imported only by the engine adapter.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.99.6"),
    ],
    targets: [
        // Foundation and IOSurface only: no KovanCore, no engine.
        .target(name: "KovanSimulatorWire"),
        .target(
            name: "KovanTerminal",
            dependencies: [
                "KovanSimulatorWire",
                .product(name: "KovanCore", package: "KovanCore"),
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            resources: [
                // Shell integration scripts: copied as a directory so names and layout survive.
                .copy("Resources/shell-integration")
            ]
        ),
        .testTarget(
            name: "KovanTerminalTests",
            dependencies: ["KovanTerminal"],
            // A short real H.264 recording of an emulator's screen, for the picture verifier (ADR-0033).
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
