// swift-tools-version:6.2
import PackageDescription

// Views, design tokens, stores and application services. Depends on protocols only (ADR-0009).
let package = Package(
    name: "KovanUI",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KovanUI", targets: ["KovanUI"])
    ],
    dependencies: [
        .package(path: "../KovanCore"),
        .package(path: "../KovanAgents"),
        .package(path: "../KovanTerminal"),
    ],
    targets: [
        .target(
            name: "KovanUI",
            dependencies: [
                .product(name: "KovanCore", package: "KovanCore"),
                .product(name: "KovanAgents", package: "KovanAgents"),
                .product(name: "KovanTerminal", package: "KovanTerminal"),
            ],
            resources: [
                .process("Resources"),
                // The editor page and the vendored Monaco keep their folder layout (ADR-0021).
                .copy("EditorWeb"),
            ]
        ),
        .testTarget(
            name: "KovanUITests",
            dependencies: ["KovanUI"],
            // A short real H.264 recording of an emulator's screen, for the device surface (ADR-0033).
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
