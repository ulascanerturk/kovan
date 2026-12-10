// swift-tools-version:6.2
import PackageDescription

// SQLite schema, migrations and repositories. This is the only package that imports GRDB.
let package = Package(
    name: "KovanPersistence",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KovanPersistence", targets: ["KovanPersistence"])
    ],
    dependencies: [
        .package(path: "../KovanCore"),
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.12.1"),
    ],
    targets: [
        .target(
            name: "KovanPersistence",
            dependencies: [
                .product(name: "KovanCore", package: "KovanCore"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "KovanPersistenceTests",
            dependencies: [
                "KovanPersistence",
                .product(name: "KovanCore", package: "KovanCore"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
