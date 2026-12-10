// swift-tools-version:6.2
import PackageDescription

// Agent CLI adapters, hook installation and the model catalog.
let package = Package(
    name: "KovanAgents",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KovanAgents", targets: ["KovanAgents"])
    ],
    dependencies: [
        .package(path: "../KovanCore")
    ],
    targets: [
        .target(
            name: "KovanAgents",
            dependencies: [
                .product(name: "KovanCore", package: "KovanCore")
            ],
            resources: [.copy("Resources/models.json")]
        ),
        .testTarget(
            name: "KovanAgentsTests",
            dependencies: ["KovanAgents"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
