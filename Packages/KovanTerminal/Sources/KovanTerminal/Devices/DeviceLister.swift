import Foundation
import KovanCore

/// The ``DeviceListing`` port over the tools on this Mac (ADR-0032): `xcrun simctl` for iOS simulators
/// and the Android SDK's `emulator` for virtual devices.
///
/// Two short, bounded, read-only runs. Without Xcode or the Android SDK the matching list is empty;
/// nothing is installed, booted or started here.
public struct DeviceLister: DeviceListing {
    /// The longest one run may take.
    static let timeout: Duration = .seconds(5)
    /// The most output read from one run, in bytes.
    static let outputBytes = 1024 * 1024
    /// The most devices of one kind that are listed.
    static let limit = 12

    private let environment: [String: String]
    private let home: URL

    /// Creates the lister.
    /// - Parameters:
    ///   - environment: where `ANDROID_HOME` / `ANDROID_SDK_ROOT` are looked up.
    ///   - home: the home directory, for the SDK's default place.
    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.environment = environment
        self.home = home
    }

    /// The simulators Xcode says are available, then the Android virtual devices.
    public func devices() async -> [LaunchableDevice] {
        async let simulators = simulators()
        async let emulators = emulators()
        return await simulators + emulators
    }

    // MARK: iOS

    private func simulators() async -> [LaunchableDevice] {
        let xcrun = URL(fileURLWithPath: "/usr/bin/xcrun")
        guard
            let listed = try? await run(xcrun, ["simctl", "list", "devices", "available", "--json"]),
            listed.status == 0, !listed.truncated
        else { return [] }
        return Self.simulators(fromJSON: listed.standardOutput)
    }

    /// The devices in `simctl list devices available --json`: `{"devices": {"<runtime>": [{"name", "udid",
    /// "state", "isAvailable"}]}}`. Only iOS runtimes, running ones first, then the newest runtime.
    static func simulators(fromJSON data: Data) -> [LaunchableDevice] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let runtimes = root["devices"] as? [String: Any]
        else { return [] }
        var found: [(version: [Int], device: LaunchableDevice)] = []
        for (runtime, value) in runtimes {
            guard let (label, version) = runtimeName(runtime), let entries = value as? [[String: Any]] else { continue }
            for entry in entries {
                guard let name = entry["name"] as? String, let udid = entry["udid"] as? String,
                    UUID(uuidString: udid) != nil, entry["isAvailable"] as? Bool ?? true
                else { continue }
                let device = LaunchableDevice(
                    kind: .iosSimulator, identifier: udid, name: name, detail: label,
                    isBooted: entry["state"] as? String == "Booted")
                found.append((version, device))
            }
        }
        let ordered = found.sorted { left, right in
            if left.device.isBooted != right.device.isBooted { return left.device.isBooted }
            if left.version != right.version { return left.version.lexicographicallyPrecedes(right.version) == false }
            return left.device.name.localizedStandardCompare(right.device.name) == .orderedAscending
        }
        return Array(ordered.map(\.device).prefix(limit))
    }

    /// "iOS 18.2" and `[18, 2]` for `com.apple.CoreSimulator.SimRuntime.iOS-18-2`; nil for a runtime that
    /// is not iOS (watchOS, tvOS, visionOS) or not of that form.
    static func runtimeName(_ identifier: String) -> (label: String, version: [Int])? {
        guard let last = identifier.split(separator: ".").last else { return nil }
        let parts = last.split(separator: "-")
        guard parts.first == "iOS" else { return nil }
        let numbers = parts.dropFirst().prefix { Int($0) != nil }.compactMap { Int($0) }
        guard !numbers.isEmpty else { return nil }
        return ("iOS " + numbers.map(String.init).joined(separator: "."), numbers)
    }

    // MARK: Android

    private func emulators() async -> [LaunchableDevice] {
        guard let emulator = Self.emulatorBinary(environment: environment, home: home),
            let listed = try? await run(emulator, ["-list-avds"]), listed.status == 0
        else { return [] }
        let text = String(bytes: listed.standardOutput, encoding: .utf8) ?? ""
        return Self.virtualDevices(fromListing: text).prefix(Self.limit).map {
            LaunchableDevice(kind: .androidEmulator, identifier: $0, name: $0, launcher: emulator.path)
        }
    }

    /// The SDK's `emulator`: under `ANDROID_HOME`, `ANDROID_SDK_ROOT` or the SDK's default place.
    static func emulatorBinary(environment: [String: String], home: URL) -> URL? {
        let roots =
            [environment["ANDROID_HOME"], environment["ANDROID_SDK_ROOT"]].compactMap { $0 }.filter { !$0.isEmpty }
            + [home.appendingPathComponent("Library/Android/sdk").path]
        return roots.map { URL(fileURLWithPath: $0).appendingPathComponent("emulator/emulator") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The names in `emulator -list-avds`: one per line. The tool sometimes prints notices among them;
    /// only lines that can be a virtual device's name (letters, digits, `.`, `_`, `-`) are taken.
    static func virtualDevices(fromListing text: String) -> [String] {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("-") && $0.allSatisfy(allowed.contains) }
    }

    // MARK: Runs

    private func run(_ executable: URL, _ arguments: [String]) async throws -> BoundedProcess.Outcome {
        try await BoundedProcess.run(
            executable: executable, arguments: arguments, input: Data(), timeout: Self.timeout,
            outputLimit: Self.outputBytes,
            environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home.path, "LC_ALL": "C"])
    }
}
