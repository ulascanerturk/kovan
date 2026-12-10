// swift-tools-version:6.2
import PackageDescription

// Message schema and the EventBridge socket server.
//
// `KovanIPCWire` is the Foundation-free part both the server and the `kovan-hook` helper agree on
// (schema version, field names, limits, JSON string escaping). `kovan-hook` depends on it alone.
let package = Package(
    name: "KovanIPC",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "KovanIPC", targets: ["KovanIPC"]),
        .library(name: "KovanIPCWire", targets: ["KovanIPCWire"]),
    ],
    dependencies: [
        .package(path: "../KovanCore")
    ],
    targets: [
        .target(name: "KovanIPCWire"),
        .target(
            name: "KovanIPC",
            dependencies: [
                "KovanIPCWire",
                .product(name: "KovanCore", package: "KovanCore"),
            ]
        ),
        .testTarget(
            name: "KovanIPCTests",
            dependencies: ["KovanIPC", "KovanIPCWire"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
