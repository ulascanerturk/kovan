// swift-tools-version:6.2
import PackageDescription

// Kovan's simulator helper (ADR-0034, design §15.16): an XPC service inside the app bundle and the only
// code in the repository that loads the iOS simulator's undocumented frameworks. It reads a booted
// simulator's screen surface and sends it touches, buttons and keys; Kovan's own process never loads
// those frameworks, so a framework that changed with an Xcode update ends this process, not Kovan.
// `SimBridgeCore` holds what needs no framework (paths, verified versions, the steps of a swipe), so
// tests can drive it; `kovan-simbridge` is the service; `simbridge-check` is a development tool.
let package = Package(
    name: "kovan-simbridge",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "kovan-simbridge", targets: ["kovan-simbridge"]),
        // For the Xcode project's XPC service target, which builds the service's sources against it.
        .library(name: "SimBridgeCore", targets: ["SimBridgeCore"]),
    ],
    dependencies: [
        .package(path: "../../Packages/KovanTerminal"),
        .package(path: "../../Packages/KovanCore"),
    ],
    targets: [
        .target(name: "SimBridgeCore"),
        .executableTarget(
            name: "kovan-simbridge",
            dependencies: [
                "SimBridgeCore",
                .product(name: "KovanSimulatorWire", package: "KovanTerminal"),
            ]
        ),
        // Not shipped: drives Kovan's side of the bridge against a real simulator, for
        // `scripts/verify-simbridge.sh` — the check to repeat with every new Xcode.
        .executableTarget(
            name: "simbridge-check",
            dependencies: [
                .product(name: "KovanTerminal", package: "KovanTerminal"),
                .product(name: "KovanCore", package: "KovanCore"),
            ]
        ),
        .testTarget(name: "SimBridgeCoreTests", dependencies: ["SimBridgeCore"]),
    ],
    swiftLanguageModes: [.v6]
)
