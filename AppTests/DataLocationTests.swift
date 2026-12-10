import Foundation
import Testing

@testable import Kovan

@Suite("Data locations")
struct DataLocationTests {
    private let bundle = URL(fileURLWithPath: "/Applications/Kovan.app")
    private let home = FileManager.default.homeDirectoryForCurrentUser.path

    @Test("an unbundled build keeps everything under a temporary directory, never in the user's home")
    func unbundled() {
        let location = DataLocation.make(environment: [:], isBundled: false, bundleURL: bundle)

        #expect(location.directory.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        #expect(location.profilesDirectory.path.hasPrefix(location.directory.path))
        #expect(!location.profilesDirectory.path.contains("/.kovan/"))
        #expect(!location.directory.path.contains("Application Support"))
        #expect(location.hookPath == nil)
    }

    @Test("the bundled app uses Application Support and ~/.kovan/profiles")
    func bundled() {
        let location = DataLocation.make(environment: [:], isBundled: true, bundleURL: bundle)

        #expect(location.directory.path.hasSuffix("/Library/Application Support/Kovan"))
        #expect(location.profilesDirectory.path == home + "/.kovan/profiles")
    }

    @Test("overrides win for both kinds of build; an empty value is no override")
    func overrides() {
        let environment = ["KOVAN_DATA_DIR": "/tmp/k/data", "KOVAN_PROFILES_DIR": "/tmp/k/profiles"]
        for isBundled in [true, false] {
            let location = DataLocation.make(environment: environment, isBundled: isBundled, bundleURL: bundle)
            #expect(location.directory.path == "/tmp/k/data")
            #expect(location.profilesDirectory.path == "/tmp/k/profiles")
        }
        let empty = DataLocation.make(environment: ["KOVAN_DATA_DIR": ""], isBundled: true, bundleURL: bundle)
        #expect(empty.directory.path.hasSuffix("/Library/Application Support/Kovan"))
    }

    @Test("the hook helper is taken from the environment only when it is an executable file")
    func hook() {
        let missing = DataLocation.make(
            environment: ["KOVAN_HOOK_PATH": "/nonexistent/kovan-hook"], isBundled: false, bundleURL: bundle)
        #expect(missing.hookPath == nil)
        let present = DataLocation.make(
            environment: ["KOVAN_HOOK_PATH": "/bin/sh"], isBundled: false, bundleURL: bundle)
        #expect(present.hookPath == "/bin/sh")
    }

    @Test("the bundled app finds the helper the build embedded in Contents/Helpers, and only there")
    func bundledHook() throws {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-bundle-\(UUID().uuidString)/Kovan.app", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let helpers = app.appendingPathComponent("Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        #expect(DataLocation.make(environment: [:], isBundled: true, bundleURL: app).hookPath == nil)

        let hook = helpers.appendingPathComponent("kovan-hook")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: hook)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        #expect(DataLocation.make(environment: [:], isBundled: true, bundleURL: app).hookPath == hook.path)
    }

    @Test("the socket is run/kovan.sock in the data directory when that path fits")
    func socketStandard() {
        let location = DataLocation.make(environment: ["KOVAN_DATA_DIR": "/tmp/k"], isBundled: false, bundleURL: bundle)
        #expect(location.socketURL.path == "/tmp/k/run/kovan.sock")
    }

    @Test("a data directory with a long path gets a short, stable socket path of its own")
    func socketFallback() {
        let long = "/tmp/" + String(repeating: "x", count: 120)
        let location = DataLocation.make(environment: ["KOVAN_DATA_DIR": long], isBundled: false, bundleURL: bundle)
        let again = DataLocation.make(environment: ["KOVAN_DATA_DIR": long], isBundled: false, bundleURL: bundle)
        let other = DataLocation.make(environment: ["KOVAN_DATA_DIR": long + "y"], isBundled: false, bundleURL: bundle)

        #expect(location.socketURL.path.utf8.count <= 103)
        #expect(location.socketURL == again.socketURL)
        #expect(location.socketURL != other.socketURL)
        #expect(!location.socketURL.path.hasPrefix(long))
    }

    @Test("the bundled app looks for existing accounts in the user's home")
    func accountsHomeBundled() {
        let location = DataLocation.make(environment: [:], isBundled: true, bundleURL: bundle)
        #expect(location.accountsHome?.path == home)
    }

    @Test("a development build looks for existing accounts only in a home it was given, never in the real one")
    func accountsHomeUnbundled() {
        #expect(DataLocation.make(environment: [:], isBundled: false, bundleURL: bundle).accountsHome == nil)
        #expect(DataLocation.make(environment: ["HOME": home], isBundled: false, bundleURL: bundle).accountsHome == nil)
        let temporary = DataLocation.make(environment: ["HOME": "/tmp/k/home"], isBundled: false, bundleURL: bundle)
        #expect(temporary.accountsHome?.path == "/tmp/k/home")
        let explicit = DataLocation.make(
            environment: ["HOME": home, "KOVAN_ACCOUNTS_HOME": "/tmp/k/accounts"], isBundled: false, bundleURL: bundle)
        #expect(explicit.accountsHome?.path == "/tmp/k/accounts")
    }
}
