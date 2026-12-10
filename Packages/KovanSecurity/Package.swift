// swift-tools-version:6.2
import PackageDescription

// Keychain access and log masking.
let package = Package(
    name: "KovanSecurity",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KovanSecurity", targets: ["KovanSecurity"])
    ],
    dependencies: [
        .package(path: "../KovanCore")
    ],
    targets: [
        .target(
            name: "KovanSecurity",
            dependencies: [
                .product(name: "KovanCore", package: "KovanCore")
            ]
        ),
        .testTarget(
            name: "KovanSecurityTests",
            dependencies: [
                "KovanSecurity",
                .product(name: "KovanCore", package: "KovanCore"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
