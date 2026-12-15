import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("Device lister", .timeLimit(.minutes(1)))
struct DeviceListerTests {
    /// The shape `xcrun simctl list devices available --json` prints (Xcode 16), shortened.
    private static let simctl = """
        {
          "devices" : {
            "com.apple.CoreSimulator.SimRuntime.iOS-17-5" : [
              { "name" : "iPhone 15", "udid" : "11111111-1111-4111-8111-111111111111", "state" : "Shutdown",
                "isAvailable" : true }
            ],
            "com.apple.CoreSimulator.SimRuntime.iOS-18-2" : [
              { "name" : "iPhone 16 Pro", "udid" : "22222222-2222-4222-8222-222222222222", "state" : "Shutdown",
                "isAvailable" : true },
              { "name" : "iPad Air", "udid" : "33333333-3333-4333-8333-333333333333", "state" : "Booted",
                "isAvailable" : true },
              { "name" : "Bozuk", "udid" : "not-a-udid; echo sizdim", "state" : "Shutdown", "isAvailable" : true },
              { "name" : "Yok", "udid" : "44444444-4444-4444-8444-444444444444", "state" : "Shutdown",
                "isAvailable" : false }
            ],
            "com.apple.CoreSimulator.SimRuntime.watchOS-11-2" : [
              { "name" : "Apple Watch", "udid" : "55555555-5555-4555-8555-555555555555", "state" : "Shutdown",
                "isAvailable" : true }
            ],
            "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4" : [ ]
          }
        }
        """

    private func temporaryHome() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("kovan-devices-\(UUID().uuidString)")
    }

    /// Puts a stand-in for the SDK's `emulator` under a root; it prints `listing` for `-list-avds`.
    private func installEmulator(under root: URL, listing: String) throws -> URL {
        let binary = root.appendingPathComponent("emulator/emulator")
        try FileManager.default.createDirectory(
            at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        let script = "#!/bin/sh\n[ \"$1\" = -list-avds ] && printf '\(listing)'\n"
        try Data(script.utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return binary
    }

    @Test("iOS simulators are read from simctl: the running one first, then the newest runtime")
    func simulators() {
        let devices = DeviceLister.simulators(fromJSON: Data(Self.simctl.utf8))
        #expect(devices.map(\.name) == ["iPad Air", "iPhone 16 Pro", "iPhone 15"])
        #expect(devices.map(\.detail) == ["iOS 18.2", "iOS 18.2", "iOS 17.5"])
        #expect(devices.map(\.isBooted) == [true, false, false])
        // An identifier that is not a UDID never becomes part of a command.
        #expect(devices.allSatisfy { $0.kind == .iosSimulator && UUID(uuidString: $0.identifier) != nil })
        #expect(DeviceLister.simulators(fromJSON: Data("not json".utf8)).isEmpty)
        #expect(DeviceLister.simulators(fromJSON: Data(#"{"devices":{}}"#.utf8)).isEmpty)
    }

    @Test("only iOS runtimes are named; a device family suffix does not confuse the version")
    func runtimes() {
        #expect(DeviceLister.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-18-2")?.label == "iOS 18.2")
        #expect(DeviceLister.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-26-0")?.version == [26, 0])
        #expect(
            DeviceLister.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4")?.label == "iOS 27.2")
        #expect(DeviceLister.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-11-2") == nil)
        #expect(DeviceLister.runtimeName("iOS") == nil)
    }

    @Test("at most twelve simulators are listed")
    func limit() {
        let entries = (0..<30).map { index in
            #"{"name":"Cihaz \#(index)","udid":"\#(UUID().uuidString)","state":"Shutdown","isAvailable":true}"#
        }
        let runtime = "com.apple.CoreSimulator.SimRuntime.iOS-18-2"
        let json = #"{"devices":{"\#(runtime)":[\#(entries.joined(separator: ","))]}}"#
        #expect(DeviceLister.simulators(fromJSON: Data(json.utf8)).count == DeviceLister.limit)
    }

    @Test("Android virtual devices are the lines that can be a name; notices among them are skipped")
    func virtualDevices() {
        let listing = """
            INFO    | Storing crashdata in: /tmp/android-ada/emu-crash.db
            Pixel_8_API_35
            Medium.Tablet-1
              Wear_OS
            -not-a-name
            two words

            """
        #expect(
            DeviceLister.virtualDevices(fromListing: listing) == ["Pixel_8_API_35", "Medium.Tablet-1", "Wear_OS"])
        #expect(DeviceLister.virtualDevices(fromListing: "").isEmpty)
    }

    @Test("the emulator is looked for under ANDROID_HOME, ANDROID_SDK_ROOT and the SDK's default place")
    func emulatorBinary() throws {
        let home = temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(DeviceLister.emulatorBinary(environment: [:], home: home) == nil)

        let standard = try installEmulator(under: home.appendingPathComponent("Library/Android/sdk"), listing: "")
        #expect(DeviceLister.emulatorBinary(environment: [:], home: home)?.path == standard.path)
        let custom = try installEmulator(under: home.appendingPathComponent("sdk-ozel"), listing: "")
        let environment = ["ANDROID_HOME": home.appendingPathComponent("sdk-ozel").path]
        #expect(DeviceLister.emulatorBinary(environment: environment, home: home)?.path == custom.path)
        #expect(
            DeviceLister.emulatorBinary(environment: ["ANDROID_HOME": "/yok"], home: home)?.path == standard.path)
    }

    @Test("a listing runs the SDK's tool and gives each virtual device the command that starts it")
    func listing() async throws {
        let home = temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let binary = try installEmulator(
            under: home.appendingPathComponent("Library/Android/sdk"),
            listing: #"Pixel_8\nINFO | not a device\nTablet\n"#)

        let devices = await DeviceLister(environment: [:], home: home).devices()
        let emulators = devices.filter { $0.kind == .androidEmulator }
        #expect(emulators.map(\.name) == ["Pixel_8", "Tablet"])
        #expect(emulators.first?.commands == [[binary.path, "-avd", "Pixel_8", "-no-window"]])
    }
}
