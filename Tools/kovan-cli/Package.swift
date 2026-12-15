// swift-tools-version:6.2
import PackageDescription

// The `kovan` CLI (design §11.5, ADR-0025): a process inside a Kovan session sends one control request
// over the event bridge's socket and prints the answer. `KovanCLI` holds the parsing, the socket client
// and the output, so tests can drive them; `kovan` only hands it the process's arguments.
let package = Package(
    name: "kovan-cli",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "kovan", targets: ["kovan"]),
        // For the Xcode project's `kovan-cli` target, which builds `main.swift` against it.
        .library(name: "KovanCLI", targets: ["KovanCLI"]),
    ],
    dependencies: [
        .package(path: "../../Packages/KovanIPC"),
        .package(path: "../../Packages/KovanCore"),
    ],
    targets: [
        .target(
            name: "KovanCLI",
            dependencies: [
                .product(name: "KovanIPC", package: "KovanIPC"),
                .product(name: "KovanIPCWire", package: "KovanIPC"),
                .product(name: "KovanCore", package: "KovanCore"),
            ]
        ),
        .executableTarget(name: "kovan", dependencies: ["KovanCLI"]),
        .testTarget(
            name: "KovanCLITests",
            dependencies: [
                "KovanCLI",
                .product(name: "KovanIPC", package: "KovanIPC"),
                .product(name: "KovanIPCWire", package: "KovanIPC"),
                .product(name: "KovanCore", package: "KovanCore"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)
