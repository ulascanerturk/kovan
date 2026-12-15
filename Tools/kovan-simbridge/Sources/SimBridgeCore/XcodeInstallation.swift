import Foundation

/// The Xcode whose simulator frameworks the helper loads (design §15.16).
///
/// The developer directory comes from Kovan (`xcode-select -p`). It is taken only when it is an Xcode's
/// — an absolute path without `..` that ends in `/Contents/Developer` — so the frameworks are always the
/// ones of an Xcode bundle; that they are Apple's own is enforced by the system (library validation).
public struct XcodeInstallation: Sendable, Equatable {
    /// The Xcode versions the helper was verified with.
    public static let verifiedVersions: Set<String> = ["27.3"]
    /// What a developer directory must end with.
    public static let developerDirectorySuffix = "/Contents/Developer"
    /// The simulator service's framework; installed system-wide by Xcode.
    public static let coreSimulatorPath = "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator"

    /// The developer directory.
    public let developerDirectory: String

    /// Takes a developer directory when it is an Xcode's; nil otherwise (the Command Line Tools, a
    /// relative path, a path that climbs).
    public init?(developerDirectory: String) {
        let components = developerDirectory.split(separator: "/", omittingEmptySubsequences: false)
        guard developerDirectory.hasPrefix("/"), developerDirectory.hasSuffix(Self.developerDirectorySuffix),
            !components.contains(".."), !components.contains(".")
        else { return nil }
        self.developerDirectory = developerDirectory
    }

    /// The Xcode bundle's `Contents` directory.
    public var contentsDirectory: String {
        (developerDirectory as NSString).deletingLastPathComponent
    }

    /// The framework with the simulator's screen and input.
    public var simulatorKitPath: String {
        contentsDirectory + "/SharedFrameworks/SimulatorKit.framework/SimulatorKit"
    }

    /// The file that holds Xcode's version.
    public var versionFile: String {
        contentsDirectory + "/version.plist"
    }

    /// Xcode's version ("27.3") as its `version.plist` says; "" when it cannot be read.
    public func version(contentsOf read: (String) -> Data? = { FileManager.default.contents(atPath: $0) }) -> String {
        guard let data = read(versionFile),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let version = plist["CFBundleShortVersionString"] as? String
        else { return "" }
        return version
    }

    /// Whether the helper was verified with a version: the first two numbers decide ("27.3.1" counts
    /// as "27.3").
    public static func isVerified(_ version: String) -> Bool {
        let numbers = version.split(separator: ".").prefix(2).joined(separator: ".")
        return verifiedVersions.contains(numbers)
    }
}
