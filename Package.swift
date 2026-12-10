// swift-tools-version:6.2
import PackageDescription

// Builds the app target with SwiftPM: unattended builds, the quality gate and the distributed app
// (ADR-0014, ADR-0019). `Kovan.xcodeproj` builds the same `App/` sources for the IDE.
let package = Package(
    name: "Kovan",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Kovan", targets: ["Kovan"])
    ],
    dependencies: [
        .package(path: "Packages/KovanCore"),
        .package(path: "Packages/KovanPersistence"),
        .package(path: "Packages/KovanSecurity"),
        .package(path: "Packages/KovanTerminal"),
        .package(path: "Packages/KovanIPC"),
        .package(path: "Packages/KovanAgents"),
        .package(path: "Packages/KovanUI"),
        // Software updates (ADR-0020). A binary framework, pinned with its checksum by the package.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .executableTarget(
            name: "Kovan",
            dependencies: [
                .product(name: "KovanCore", package: "KovanCore"),
                .product(name: "KovanPersistence", package: "KovanPersistence"),
                .product(name: "KovanSecurity", package: "KovanSecurity"),
                .product(name: "KovanTerminal", package: "KovanTerminal"),
                .product(name: "KovanIPC", package: "KovanIPC"),
                .product(name: "KovanAgents", package: "KovanAgents"),
                .product(name: "KovanUI", package: "KovanUI"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "App",
            exclude: ["Kovan.entitlements", "Assets.xcassets"],
            // Inside Kovan.app the framework lives in Contents/Frameworks (scripts/make-app.sh).
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(
            name: "KovanAppTests",
            dependencies: ["Kovan"],
            path: "AppTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
