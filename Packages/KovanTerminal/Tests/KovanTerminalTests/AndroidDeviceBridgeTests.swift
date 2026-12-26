import Foundation
import KovanCore
import Testing
import os

@testable import KovanTerminal

/// The bridge against a stand-in `adb`: a shell script that answers the four kinds of call the bridge makes.
@Suite("Android device bridge", .timeLimit(.minutes(1)))
struct AndroidDeviceBridgeTests {
    private static let sps: [UInt8] = [0x67, 0x42, 0x00, 0x1F, 0xAA]
    private static let pps: [UInt8] = [0x68, 0xCE, 0x3C, 0x80]
    private static let key: [UInt8] = [0x65, 0x88, 0x84, 0x00, 0x33, 0xFF]
    private static let delta: [UInt8] = [0x41, 0x9A, 0x01, 0x02]

    /// A directory with a stand-in `adb`. A recording prints `stream.h264` and ends, `recordings` times;
    /// after that it stays silent until it is stopped. With `staysOpen` the first recording prints the
    /// stream and then stays open, like a device whose screen stopped changing.
    private func makeTools(recordings: Int, stream: [UInt8], staysOpen: Bool = false) throws -> URL {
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
              "-s emulator-5558 shell wm size") printf 'Physical size: 1080x2400\\n' ;;
              *"exec-out screenrecord"*)
                echo "$*" >> "$DIR/recordings.log"
                count=$(wc -l < "$DIR/recordings.log")
                if [ \(staysOpen ? 1 : 0) -eq 1 ]; then cat "$DIR/stream.h264"; exec sleep 30; fi
                if [ "$count" -le \(recordings) ]; then cat "$DIR/stream.h264"; else exec sleep 30; fi ;;
              "-s emulator-5558 shell")
                echo "opened" >> "$DIR/shells.log"
                while IFS= read -r line; do
                  [ "$line" = exit ] && break
                  echo "$line" >> "$DIR/inputs.log"
                done ;;
            esac
            """
        let adb = directory.appendingPathComponent("adb")
        try Data(script.utf8).write(to: adb)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: adb.path)
        return directory
    }

    /// The stand-in streams are not H.264 a decoder would take: a decoder that takes anything stands in.
    private func bridge(_ tools: URL) -> AndroidDeviceBridge {
        let log = VerifierLog()
        return AndroidDeviceBridge(adb: tools.appendingPathComponent("adb"), home: tools, retryDelay: 0.01) { _, _ in
            MarkerVerifier(log: log, takesAnything: true)
        }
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
            if events.count == 9 { break }
        }
        #expect(events.first == .size(width: 1080, height: 2400), "input is in the device's own pixels")
        events.removeFirst()
        let recording: [DeviceScreenEvent] = [
            .parameters(sps: Data(Self.sps), pps: Data(Self.pps)), .frame(Data(Self.key), isKeyframe: true),
            .frame(Data(Self.delta), isKeyframe: false), .interrupted,
        ]
        #expect(events == recording + recording, "a picture before the first keyframe is not shown")
        let started = lines(of: "recordings.log", in: tools)
        #expect(started.count >= 2)
        #expect(
            started.first
                == "-s emulator-5558 exec-out screenrecord --output-format=h264 --size 720x1600 --bit-rate 8000000 "
                + "--time-limit 180 -", "a large screen is recorded smaller")
    }

    @Test("the last picture of a change arrives although nothing follows it: a quiet stream is not waited on")
    func quietStream() async throws {
        let stream = [0, 0, 0, 1] + Self.sps + [0, 0, 0, 1] + Self.pps + [0, 0, 0, 1] + Self.key
        let tools = try makeTools(recordings: 0, stream: stream, staysOpen: true)
        defer { try? FileManager.default.removeItem(at: tools) }
        var events: [DeviceScreenEvent] = []
        let started = Date()
        for await event in bridge(tools).screen(of: "emulator-5558") {
            events.append(event)
            if events.count == 3 { break }
        }
        #expect(
            events == [
                .size(width: 1080, height: 2400), .parameters(sps: Data(Self.sps), pps: Data(Self.pps)),
                .frame(Data(Self.key), isKeyframe: true),
            ])
        #expect(Date().timeIntervalSince(started) < 20, "long before the recording would end by itself")
    }

    @Test("a device that never gives a picture is given up; without adb or with a bad serial nothing runs")
    func givesUp() async throws {
        let tools = try makeTools(recordings: 1000, stream: [])
        defer { try? FileManager.default.removeItem(at: tools) }
        var events: [DeviceScreenEvent] = []
        for await event in bridge(tools).screen(of: "emulator-5558") { events.append(event) }
        #expect(events == [.size(width: 1080, height: 2400), .ended])
        let tried = lines(of: "recordings.log", in: tools)
        #expect(tried.count == AndroidDeviceBridge.maximumFailures)
        #expect(tried.first?.contains("--size 720x1600") == true)
        #expect(tried.dropFirst().allSatisfy { !$0.contains("--size") }, "then at the screen's own size")

        var none: [DeviceScreenEvent] = []
        for await event in AndroidDeviceBridge(adb: nil).screen(of: "emulator-5558") { none.append(event) }
        #expect(none == [.ended])
        var bad: [DeviceScreenEvent] = []
        for await event in bridge(tools).screen(of: "-e ; reboot") { bad.append(event) }
        #expect(bad == [.ended])
        #expect(lines(of: "recordings.log", in: tools).count == AndroidDeviceBridge.maximumFailures)
    }

    // MARK: Input

    @Test("inputs are lines written to one shell of the device that stays open; nothing to send writes nothing")
    func input() async throws {
        let tools = try makeTools(recordings: 0, stream: [])
        defer { try? FileManager.default.removeItem(at: tools) }
        let bridge = bridge(tools)
        await bridge.send(.touch(.down, x: 540, y: 1200), to: "emulator-5558")
        await bridge.send(.touch(.move, x: 540, y: 1100), to: "emulator-5558")
        await bridge.send(.touch(.up, x: 540, y: 1000), to: "emulator-5558")
        await bridge.send(.text("iki kelime"), to: "emulator-5558")
        await bridge.send(.key(.back), to: "emulator-5558")
        await bridge.send(.text("ğ"), to: "emulator-5558")
        await bridge.send(.tap(x: 1, y: 1), to: "--help")
        let expected = [
            "input motionevent DOWN 540 1200", "input motionevent MOVE 540 1100", "input motionevent UP 540 1000",
            "input text 'iki%skelime'", "input keyevent 4",
        ]
        for _ in 0..<400 where lines(of: "inputs.log", in: tools).count < expected.count {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(lines(of: "inputs.log", in: tools) == expected, "in the order they were sent")
        #expect(lines(of: "shells.log", in: tools) == ["opened"], "one shell for all of them")
        #expect(AndroidDeviceBridge.isSerial("emulator-5554") && AndroidDeviceBridge.isSerial("192.168.1.5:5555"))
        #expect(!AndroidDeviceBridge.isSerial("") && !AndroidDeviceBridge.isSerial("a b"))
    }

    @Test("the device's shell ends when its screen is no longer read")
    func shellEnds() async throws {
        let stream = [0, 0, 0, 1] + Self.sps + [0, 0, 0, 1] + Self.pps + [0, 0, 0, 1] + Self.key
        let tools = try makeTools(recordings: 0, stream: stream, staysOpen: true)
        defer { try? FileManager.default.removeItem(at: tools) }
        let bridge = bridge(tools)
        for await _ in bridge.screen(of: "emulator-5558") {
            await bridge.send(.key(.home), to: "emulator-5558")
            break
        }
        for _ in 0..<400 where lines(of: "inputs.log", in: tools).isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(lines(of: "inputs.log", in: tools) == ["input keyevent 3"])
        // A later input opens a new shell: the first one went with the screen.
        await bridge.send(.key(.back), to: "emulator-5558")
        for _ in 0..<400 where lines(of: "shells.log", in: tools).count < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(lines(of: "shells.log", in: tools).count == 2)
    }

    @Test("a large screen is recorded smaller, with its proportions and even sides; a small one as it is")
    func recordingSize() {
        #expect(AndroidDeviceBridge.recordingSize(forScreen: (1080, 2400)) == "720x1600")
        #expect(AndroidDeviceBridge.recordingSize(forScreen: (2560, 1600)) == "1600x1000")
        #expect(AndroidDeviceBridge.recordingSize(forScreen: (1080, 1920)) == "900x1600")
        #expect(AndroidDeviceBridge.recordingSize(forScreen: (1440, 3120)) == "738x1600")
        #expect(AndroidDeviceBridge.recordingSize(forScreen: (720, 1600)) == nil)
        #expect(AndroidDeviceBridge.recordingSize(forScreen: (480, 800)) == nil)

        let plain = try? #require(AndroidDeviceBridge.screenSize(fromReport: "Physical size: 1080x2400\n"))
        #expect(plain?.width == 1080 && plain?.height == 2400)
        let overridden = AndroidDeviceBridge.screenSize(
            fromReport: "Physical size: 1080x2400\nOverride size: 720x1280\n")
        #expect(overridden?.width == 720 && overridden?.height == 1280, "what the user set counts")
        #expect(AndroidDeviceBridge.screenSize(fromReport: "error: device offline") == nil)
        #expect(AndroidDeviceBridge.screenSize(fromReport: "") == nil)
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
    .enabled(if: ProcessInfo.processInfo.environment["KOVAN_DEVICE_E2E"] != nil), .timeLimit(.minutes(2)),
    // One at a time: a device gives its screen to one recording.
    .serialized)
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
            case .size(let width, let height):
                #expect(width > 0 && height > 0)
            case .interrupted, .ended, .surface, .surfaceChanged, .notice:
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

    /// Measures, and prints, how long the device's screen takes to answer: from a key being sent to the
    /// first picture that follows, and how long each of a run of touch moves takes to write.
    @Test("a key press shows up in the stream within a fraction of a second")
    func latency() async throws {
        let name = try #require(ProcessInfo.processInfo.environment["KOVAN_DEVICE_E2E"])
        let bridge = AndroidDeviceBridge()
        let serial = try #require(await bridge.serial(ofVirtualDevice: name))
        let pictures = OSAllocatedUnfairLock(initialState: [Date]())
        let reader = Task {
            for await event in bridge.screen(of: serial) {
                if case .frame = event { pictures.withLock { $0.append(Date()) } }
            }
        }
        defer { reader.cancel() }
        try await Task.sleep(for: .seconds(2))
        await bridge.send(.key(.home), to: serial)
        try await Task.sleep(for: .seconds(2))

        var delays: [Double] = []
        for round in 0..<8 {
            let sent = Date()
            await bridge.send(.key(round.isMultiple(of: 2) ? .recents : .home), to: serial)
            var first: Date?
            for _ in 0..<400 where first == nil {
                try await Task.sleep(for: .milliseconds(5))
                first = pictures.withLock { $0.first { $0 > sent } }
            }
            if let first { delays.append(first.timeIntervalSince(sent) * 1000) }
            try await Task.sleep(for: .milliseconds(1500))
        }
        let moves = Date()
        await bridge.send(.touch(.down, x: 540, y: 1500), to: serial)
        for step in 1...30 { await bridge.send(.touch(.move, x: 540, y: 1500 - step * 20), to: serial) }
        await bridge.send(.touch(.up, x: 540, y: 900), to: serial)
        let writing = Date().timeIntervalSince(moves) * 1000 / 32
        try await Task.sleep(for: .seconds(1))
        await bridge.send(.key(.home), to: serial)

        let sorted = delays.sorted()
        print(
            String(
                format: "latency: key → first picture: median %.0f ms (min %.0f, max %.0f, n=%d) · touch write %.2f ms",
                sorted.isEmpty ? -1 : sorted[sorted.count / 2], sorted.first ?? -1, sorted.last ?? -1, sorted.count,
                writing))
        #expect(sorted.count >= 6)
        #expect((sorted.isEmpty ? 9999 : sorted[sorted.count / 2]) < 500)
    }

    /// The gesture that froze the pane: a swipe up from the navigation handle opens the overview, with
    /// large pictures whose pieces arrive far apart. Every picture the bridge hands out is decoded here,
    /// as the pane's decoder would: none may be refused.
    @Test("the overview gesture: every picture that is handed out decodes")
    func overviewGesture() async throws {
        let name = try #require(ProcessInfo.processInfo.environment["KOVAN_DEVICE_E2E"])
        let bridge = AndroidDeviceBridge()
        let serial = try #require(await bridge.serial(ofVirtualDevice: name))
        let results = OSAllocatedUnfairLock(initialState: (pictures: 0, refused: 0, restarts: 0, size: (0, 0)))
        let reader = Task {
            var decoder: VideoToolboxVerifier?
            for await event in bridge.screen(of: serial) {
                switch event {
                case .size(let width, let height): results.withLock { $0.size = (width, height) }
                case .parameters(let sps, let pps): decoder = VideoToolboxVerifier(sps: sps, pps: pps)
                case .frame(let unit, _):
                    let taken = decoder?.accepts(unit) ?? false
                    results.withLock {
                        $0.pictures += 1
                        if !taken { $0.refused += 1 }
                    }
                case .interrupted: results.withLock { $0.restarts += 1 }
                case .ended, .surface, .surfaceChanged, .notice: break
                }
            }
        }
        defer { reader.cancel() }
        try await Task.sleep(for: .seconds(2))
        let size = results.withLock { $0.size }
        try #require(size.0 > 0 && size.1 > 0)
        for _ in 0..<6 {
            let x = size.0 / 2
            let from = size.1 - 25
            let to = Int(Double(size.1) * 0.45)
            await bridge.send(.touch(.down, x: x, y: from), to: serial)
            for step in 1...14 {
                try await Task.sleep(for: .milliseconds(25))
                await bridge.send(.touch(.move, x: x, y: from + (to - from) * step / 14), to: serial)
            }
            try await Task.sleep(for: .milliseconds(250))
            await bridge.send(.touch(.up, x: x, y: to), to: serial)
            try await Task.sleep(for: .seconds(2))
            await bridge.send(.key(.home), to: serial)
            try await Task.sleep(for: .milliseconds(1500))
        }
        let outcome = results.withLock { $0 }
        print("overview: \(outcome.pictures) pictures · refused \(outcome.refused) · restarts \(outcome.restarts)")
        #expect(outcome.pictures > 50)
        #expect(outcome.refused == 0, "a picture that does not decode freezes the pane")
        #expect(outcome.restarts == 0, "no recording had to be started again")
    }
}
