// swift-tools-version:6.2
import PackageDescription

// The helper binary agent CLIs call as a hook. Depends only on the Foundation-free wire module of
// the IPC package (schema version, limits, JSON escaping), never on Foundation, KovanCore or the server.
// `-static-stdlib` is no longer supported on Apple platforms; the Swift runtime comes from the OS
// (dyld shared cache), which keeps start-up cheap without linking Foundation.
let package = Package(
    name: "kovan-hook",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "kovan-hook", targets: ["kovan-hook"])
    ],
    dependencies: [
        .package(path: "../../Packages/KovanIPC")
    ],
    targets: [
        .executableTarget(
            name: "kovan-hook",
            dependencies: [
                .product(name: "KovanIPCWire", package: "KovanIPC")
            ],
            linkerSettings: [
                // The default build system links Foundation into every executable; nothing here uses
                // it, so let the linker drop it (and libobjc) again to keep start-up lean.
                .unsafeFlags(["-Xlinker", "-dead_strip_dylibs"])
            ]
        )
    ],
    swiftLanguageModes: [.v6]
)
