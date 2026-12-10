// swift-tools-version:6.2
import PackageDescription

// F0-TERM-01 spike: SwiftTerm + own PTY + Metal rendering, measured against NFR-01 and NFR-06.
// Throwaway measurement code — not part of the app, not covered by the package quality gates.
let package = Package(
    name: "TermSpike",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.99.6")
    ],
    targets: [
        .executableTarget(
            name: "TermSpike",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")]
        )
    ],
    swiftLanguageModes: [.v6]
)
