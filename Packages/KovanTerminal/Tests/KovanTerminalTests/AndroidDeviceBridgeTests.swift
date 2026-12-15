import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

/// The bridge against a stand-in `adb`: a shell script that answers the four kinds of call the bridge makes.
@Suite("Android device bridge", .timeLimit(.minutes(1)))
struct AndroidDeviceBridgeTests {
    private static let sps: [UInt8] = [0x67, 0x42, 0x00, 0x1F, 0xAA]
    private static let pps: [UInt8] = [0x68, 0xCE, 0x3C, 0x80]
    private static let key: [UInt8] = [0x65, 0x88, 0x84, 0x00, 0x33, 0xFF]
    private static let delta: [UInt8] = [0x41, 0x9A, 0x01, 0x02]

    /// A directory with a stand-in `adb`. A recording prints `stream.h264` and ends, `recordings` times;
    /// after that it stays silent until it is stopped.
    private func makeTools(recordings: Int, stream: [UInt8]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-adb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(stream).write(to: directory.appendingPathComponent("stream.h264"))
        let script = """
            #!/bin/sh
            DIR="$(dirname "$0")"
            case "$*" in
              "devices")
                printf 'List of devices attached\\nemulator-5554\\tdevice\\nemulator-5556\\toffline\\n'
                printf 'R58M123\\tdevice\\nemulator-5558\\tdevice\\n\\n' ;;
              "-s emulator-5554 emu avd name") printf 'Tablet\\r\\nOK\\r\\n' ;;
              "-s emulator-5558 emu avd name") printf 'Pixel_8\\r\\nOK\\r\\n' ;;
              *"exec-out screenrecord"*)
                echo "$*" >> "$DIR/recordings.log"
                count=$(wc -l < "$DIR/recordings.log")
                if [ "$count" -le \(recordings) ]; then cat "$DIR/stream.h264"; else exec sleep 30; fi ;;
              *" shell "*) echo "$*" >> "$DIR/inputs.log" ;;
            esac
            """
        let adb = directory.appendingPathComponent("adb")
        try Data(script.utf8).write(to: adb)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adb.path)
        return directory
    }

    private func bridge(_ tools: URL) -> AndroidDeviceBridge {
        AndroidDeviceBridge(adb: tools.appendingPathComponent("adb"), home: tools, retryDelay: 0.01)
    }

    private func lines(of name: String, in tools: URL) -> [String] {
        ((try? String(contentsOf: tools.appendingPathComponent(name), encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
    }

    // MARK: Serial

    @Test("the emulator of a virtual device is found by asking each one that is online for its name")
    func serial() async throws {
        let tools = try makeTools(recordings: 0, stream: [])
        defer { try? FileManager.default.removeItem(at: tools) }
        let bridge = bridge(tools)
        #expect(await bridge.serial(ofVirtualDevice: "Pixel_8") == "emulator-5558")
        #expect(await bridge.serial(ofVirtualDevice: "Tablet") == "emulator-5554")
        #expect(await bridge.serial(ofVirtualDevice: "Yok") == nil)
        #expect(await AndroidDeviceBridge(adb: nil).serial(ofVirtualDevice: "Pixel_8") == nil)
    }

    @Test("only emulators that are ready count; phones and emulators still starting do not")
    func listing() {
        let text =
            "List of devices attached\nemulator-5554\tdevice\nemulator-5556\toffline\nR58M123\tdevice\n"
            + "emulator-5558   device product:sdk model:Pixel\nemulator-x\tdevice\n* daemon started *\n"
        #expect(AndroidDeviceBridge.onlineEmulators(fromListing: text) == ["emulator-5554", "emulator-5558"])
        #expect(AndroidDeviceBridge.onlineEmulators(fromListing: "").isEmpty)
    }

    // MARK: Screen

    @Test("a recording becomes parameters and pictures; when it ends another one is started")
    func screen() async throws {
        let stream =
            [0, 0, 0, 1] + Self.delta + [0, 0, 0, 1] + Self.sps + [0, 0, 0, 1] + Self.pps + [0, 0, 0, 1] + Self.key
            + [0, 0, 0, 1] + Self.delta
        let tools = try makeTools(recordings: 2, stream: stream)
        defer { try? FileManager.default.removeItem(at: tools) }

        var events: [DeviceScreenEvent] = []
        for await event in bridge(tools).screen(of: "emulator-5558") {
            events.append(event)
            if events.count == 8 { break }
        }
        let recording: [DeviceScreenEvent] = [
            .parameters(sps: Data(Self.sps), pps: Data(Self.pps)), .frame(Data(Self.key), isKeyframe: true),
            .frame(Data(Self.delta), isKeyframe: false), .interrupted,
        ]
        #expect(events == recording + recording, "a picture before the first keyframe is not shown")
        let started = lines(of: "recordings.log", in: tools)
        #expect(started.count >= 2)
        #expect(
            started.first
                == "-s emulator-5558 exec-out screenrecord --output-format=h264 --bit-rate 8000000 --time-limit 180 -")
    }

    @Test("a device that never gives a picture is given up; without adb or with a bad serial nothing runs")
    func givesUp() async throws {
        let tools = try makeTools(recordings: 1000, stream: [])
        defer { try? FileManager.default.removeItem(at: tools) }
        var events: [DeviceScreenEvent] = []
        for await event in bridge(tools).screen(of: "emulator-5558") { events.append(event) }
        #expect(events == [.ended])
        #expect(lines(of: "recordings.log", in: tools).count == AndroidDeviceBridge.maximumFailures)

        var none: [DeviceScreenEvent] = []
        for await event in AndroidDeviceBridge(adb: nil).screen(of: "emulator-5558") { none.append(event) }
        #expect(none == [.ended])
        var bad: [DeviceScreenEvent] = []
        for await event in bridge(tools).screen(of: "-e ; reboot") { bad.append(event) }
        #expect(bad == [.ended])
        #expect(lines(of: "recordings.log", in: tools).count == AndroidDeviceBridge.maximumFailures)
    }

    // MARK: Input

    @Test("an input is one shell command of the device; one that has nothing to send is not run")
    func input() async throws {
        let tools = try makeTools(recordings: 0, stream: [])
        defer { try? FileManager.default.removeItem(at: tools) }
        let bridge = bridge(tools)
        await bridge.send(.tap(x: 540, y: 1200), to: "emulator-5558")
        await bridge.send(.text("iki kelime"), to: "emulator-5558")
        await bridge.send(.key(.back), to: "emulator-5558")
        await bridge.send(.text("ğ"), to: "emulator-5558")
        await bridge.send(.tap(x: 1, y: 1), to: "--help")
        #expect(
            lines(of: "inputs.log", in: tools) == [
                "-s emulator-5558 shell input tap 540 1200", "-s emulator-5558 shell input text 'iki%skelime'",
                "-s emulator-5558 shell input keyevent 4",
            ])
        #expect(AndroidDeviceBridge.isSerial("emulator-5554") && AndroidDeviceBridge.isSerial("192.168.1.5:5555"))
        #expect(!AndroidDeviceBridge.isSerial("") && !AndroidDeviceBridge.isSerial("a b"))
    }

    @Test("adb is the SDK's own, looked for where the emulator is")
    func findsADB() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-adb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(AndroidDeviceBridge.findADB(environment: [:], home: home) == nil)
        let adb = home.appendingPathComponent("Library/Android/sdk/platform-tools/adb")
        try FileManager.default.createDirectory(at: adb.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: adb)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adb.path)
        #expect(AndroidDeviceBridge.findADB(environment: [:], home: home)?.path == adb.path)
    }
}

/// The bridge against a real emulator. Not part of the quality gate: it runs only when
/// `KOVAN_DEVICE_E2E` names a virtual device whose emulator is running.
@Suite(
    "Android device bridge, real emulator",
    .enabled(if: ProcessInfo.processInfo.environment["KOVAN_DEVICE_E2E"] != nil), .timeLimit(.minutes(2)))
struct AndroidDeviceBridgeEndToEndTests {
    @Test("the running emulator is found, its screen arrives as H.264 pictures and it takes input")
    func endToEnd() async throws {
        let name = try #require(ProcessInfo.processInfo.environment["KOVAN_DEVICE_E2E"])
        let bridge = AndroidDeviceBridge()
        let serial = try #require(await bridge.serial(ofVirtualDevice: name))
        #expect(serial.hasPrefix("emulator-"))

        // Something has to move for pictures to keep coming.
        let mover = Task {
            for _ in 0..<6 {
                await bridge.send(.swipe(fromX: 540, fromY: 1500, toX: 540, toY: 700, milliseconds: 200), to: serial)
                await bridge.send(.swipe(fromX: 540, fromY: 700, toX: 540, toY: 1500, milliseconds: 200), to: serial)
            }
        }
        var parameters = 0
        var keyframes = 0
        var pictures = 0
        let started = Date()
        var firstPicture: TimeInterval?
        for await event in bridge.screen(of: serial) {
            switch event {
            case .parameters(let sps, let pps):
                parameters += 1
                #expect(H264AnnexBParser.kind(of: sps) == .sequenceParameters)
                #expect(H264AnnexBParser.kind(of: pps) == .pictureParameters)
            case .frame(_, let isKeyframe):
                pictures += 1
                if isKeyframe { keyframes += 1 }
                if firstPicture == nil { firstPicture = Date().timeIntervalSince(started) }
            case .interrupted, .ended:
                break
            }
            if Date().timeIntervalSince(started) > 6 { break }
        }
        mover.cancel()
        await bridge.send(.key(.home), to: serial)
        print(
            String(
                format: "e2e: %@ · first picture after %.0f ms · %d pictures in 6 s · %d keyframes", serial,
                (firstPicture ?? -1) * 1000, pictures, keyframes))
        #expect(parameters == 1 && keyframes >= 1 && pictures >= 10)
    }
}
