// swift-tools-version:6.2
import PackageDescription

// Domain model, session state machine and purpose classifier. No UI framework; also builds on Linux.
let package = Package(
    name: "KovanCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KovanCore", targets: ["KovanCore"])
    ],
    targets: [
        .target(
            name: "KovanCore"
        ),
        .testTarget(
            name: "KovanCoreTests",
            dependencies: ["KovanCore"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
