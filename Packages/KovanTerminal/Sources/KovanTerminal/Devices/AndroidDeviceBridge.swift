import Foundation
import KovanCore
import os

/// Where the tools of the Android SDK are on this Mac.
enum AndroidSDK {
    /// A tool of the SDK by its path under the SDK's root (`emulator/emulator`, `platform-tools/adb`):
    /// under `ANDROID_HOME`, `ANDROID_SDK_ROOT` or the SDK's default place; nil when it is not installed.
    static func tool(_ relativePath: String, environment: [String: String], home: URL) -> URL? {
        let roots =
            [environment["ANDROID_HOME"], environment["ANDROID_SDK_ROOT"]].compactMap { $0 }.filter { !$0.isEmpty }
            + [home.appendingPathComponent("Library/Android/sdk").path]
        return roots.map { URL(fileURLWithPath: $0).appendingPathComponent(relativePath) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

/// The ``DeviceScreenStreaming`` port over the user's own `adb` (ADR-0033).
///
/// The picture is the device's own H.264 recording, read from `adb exec-out screenrecord` for as long as
/// the pane is open; input goes through `input` commands written to one `adb shell` that stays open, so
/// a touch does not wait for a process to start. Nothing is installed on the device, and no picture is
/// written anywhere.
public struct AndroidDeviceBridge: DeviceScreenStreaming {
    /// The longest a short run (listing devices, one input) may take.
    static let runTimeout: Duration = .seconds(8)
    /// How long Android lets one recording run, in seconds: its own maximum.
    static let recordingSeconds = 180
    /// The bit rate asked for; the default of 20 Mbit/s is more than a pane needs.
    static let bitRate = 8_000_000
    /// How many recordings in a row may end without a picture before the device is given up.
    static let maximumFailures = 20
    /// The longest side of a recording, in pixels. A larger screen is recorded scaled down: at its full
    /// size the device's encoder falls behind (measured on an emulator of 1080×2400: 134–158 ms from a key
    /// to the first picture and 58 pictures in 6 s at full size, 113 ms and 79 pictures at 720×1600).
    static let maximumSide = 1600
    /// How long a recording may stay quiet, in milliseconds, before the picture being read is taken as
    /// complete. A recording sends a picture only when the screen changed, so without this the last
    /// picture of every change would wait for the next change.
    static let quietMilliseconds: Int32 = 10

    private let adb: URL?
    private let home: URL
    private let retryDelay: TimeInterval
    private let shells = InputShells()

    /// Creates the bridge.
    /// - Parameters:
    ///   - adb: the SDK's `adb`; nil when the SDK is not installed — nothing is found or shown then.
    ///   - home: the home directory `adb` runs with (its keys and the emulator's console token are there).
    ///   - retryDelay: how long to wait before a recording that gave no picture is tried again.
    public init(
        adb: URL? = AndroidDeviceBridge.findADB(),
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        retryDelay: TimeInterval = 1
    ) {
        self.adb = adb
        self.home = home
        self.retryDelay = retryDelay
    }

    /// The SDK's `adb`, looked for where the emulator is.
    public static func findADB(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL? {
        AndroidSDK.tool("platform-tools/adb", environment: environment, home: home)
    }

    private var environment: [String: String] {
        ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": home.path, "LC_ALL": "C"]
    }

    // MARK: Serial

    /// Asks every emulator that is online for the name of its virtual device (`adb -s <serial> emu avd
    /// name`) and returns the one that runs `name`.
    public func serial(ofVirtualDevice name: String) async -> String? {
        guard let adb, let listed = try? await run(adb, ["devices"]), listed.status == 0 else { return nil }
        let text = String(bytes: listed.standardOutput, encoding: .utf8) ?? ""
        for serial in Self.onlineEmulators(fromListing: text) {
            guard let answer = try? await run(adb, ["-s", serial, "emu", "avd", "name"]), answer.status == 0 else {
                continue
            }
            let lines = (String(bytes: answer.standardOutput, encoding: .utf8) ?? "")
                .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            if lines.first == name { return serial }
        }
        return nil
    }

    /// The emulators of `adb devices` that are ready: lines like `emulator-5554<TAB>device`. One that is
    /// still `offline` or `unauthorized` is not.
    static func onlineEmulators(fromListing text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard fields.count >= 2, fields[1] == "device", fields[0].hasPrefix("emulator-"),
                fields[0].dropFirst("emulator-".count).allSatisfy(\.isNumber)
            else { return nil }
            return String(fields[0])
        }
    }

    // MARK: Screen

    /// The device's recording as pictures; a recording that ends is started again.
    public func screen(of serial: String) -> AsyncStream<DeviceScreenEvent> {
        AsyncStream { continuation in
            guard let adb, Self.isSerial(serial) else {
                continuation.yield(.ended)
                continuation.finish()
                return
            }
            let recorder = Recorder(
                adb: adb, serial: serial, environment: environment, retryDelay: retryDelay,
                continuation: continuation)
            // Whoever stops reading the screen is done with the device: its input shell goes too.
            continuation.onTermination = { [shells] _ in
                recorder.stop()
                shells.close(serial)
            }
            recorder.start()
        }
    }

    /// The arguments of one recording.
    /// - Parameter size: the size to record at, as `<width>x<height>`; nil records at the screen's own.
    static func recordingArguments(serial: String, size: String? = nil) -> [String] {
        ["-s", serial, "exec-out", "screenrecord", "--output-format=h264"] + (size.map { ["--size", $0] } ?? [])
            + ["--bit-rate", String(bitRate), "--time-limit", String(recordingSeconds), "-"]
    }

    /// The screen's size in what `wm size` prints (`Physical size: 1080x2400`, and an `Override size:` line
    /// when the user changed it: the last line counts).
    static func screenSize(fromReport text: String) -> (width: Int, height: Int)? {
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            guard let value = line.split(separator: ":").last else { continue }
            let numbers = value.trimmingCharacters(in: .whitespaces).split(separator: "x").map { Int($0) }
            if numbers.count == 2, let width = numbers[0], let height = numbers[1], width > 0, height > 0 {
                return (width, height)
            }
        }
        return nil
    }

    /// The size to record a screen at: its own proportions with the longer side at most ``maximumSide``,
    /// both sides even (encoders take no odd sizes); nil for a screen that is small enough as it is.
    static func recordingSize(forScreen size: (width: Int, height: Int)) -> String? {
        let longest = max(size.width, size.height)
        guard longest > maximumSide else { return nil }
        func scaled(_ side: Int) -> Int {
            max(2, Int((Double(side) * Double(maximumSide) / Double(longest)).rounded()) / 2 * 2)
        }
        return "\(scaled(size.width))x\(scaled(size.height))"
    }

    // MARK: Input

    /// Writes the input's command to the device's shell (`adb -s <serial> shell`, opened on first use and
    /// kept); an input without a command is not sent.
    public func send(_ input: DeviceInput, to serial: String) async {
        guard let adb, Self.isSerial(serial), let command = input.shellCommand else { return }
        shells.write(command, to: serial, adb: adb, environment: environment)
    }

    /// A serial number as `adb` prints one; anything else never becomes an argument.
    static func isSerial(_ text: String) -> Bool {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:-")
        return !text.isEmpty && !text.hasPrefix("-") && text.allSatisfy(allowed.contains)
    }

    private func run(_ adb: URL, _ arguments: [String]) async throws -> BoundedProcess.Outcome {
        try await BoundedProcess.run(
            executable: adb, arguments: arguments, input: Data(), timeout: Self.runTimeout,
            outputLimit: 256 * 1024, environment: environment)
    }
}

/// Reads recordings of one device on a thread of its own until it is stopped.
///
/// `@unchecked Sendable`: the continuation is thread-safe, and the only state shared between the reading
/// thread and whoever stops the recorder (the running process and the stop flag) is behind a lock.
private final class Recorder: @unchecked Sendable {
    private struct State {
        var process: Process?
        var isStopped = false
    }

    private let adb: URL
    private let serial: String
    private let environment: [String: String]
    private let retryDelay: TimeInterval
    private let continuation: AsyncStream<DeviceScreenEvent>.Continuation
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(
        adb: URL, serial: String, environment: [String: String], retryDelay: TimeInterval,
        continuation: AsyncStream<DeviceScreenEvent>.Continuation
    ) {
        self.adb = adb
        self.serial = serial
        self.environment = environment
        self.retryDelay = retryDelay
        self.continuation = continuation
    }

    func start() {
        let thread = Thread { [self] in loop() }
        thread.name = "kovan.device-screen"
        thread.start()
    }

    /// Ends the recording that runs and starts no other.
    func stop() {
        let process = state.withLock { state -> Process? in
            state.isStopped = true
            return state.process
        }
        if let process, process.isRunning { process.terminate() }
    }

    private var isStopped: Bool { state.withLock { $0.isStopped } }

    private func loop() {
        var failures = 0
        var size: String?
        var knowsSize = false
        while !isStopped {
            // The screen's size is asked once the device answers: input is in its pixels, and a large
            // screen is recorded smaller.
            if !knowsSize, let screen = screenSize() {
                knowsSize = true
                size = AndroidDeviceBridge.recordingSize(forScreen: screen)
                continuation.yield(.size(width: screen.width, height: screen.height))
            }
            let gavePictures = record(size: size)
            if isStopped { break }
            if gavePictures {
                failures = 0
                continuation.yield(.interrupted)
            } else {
                // An encoder that does not take the smaller size is asked for the screen's own.
                size = nil
                failures += 1
                if failures >= AndroidDeviceBridge.maximumFailures {
                    continuation.yield(.ended)
                    break
                }
                Thread.sleep(forTimeInterval: retryDelay)
            }
        }
        continuation.finish()
    }

    /// What the device says its screen's size is (`wm size`); nil while it does not answer.
    private func screenSize() -> (width: Int, height: Int)? {
        let process = Process()
        process.executableURL = adb
        process.arguments = ["-s", serial, "shell", "wm", "size"]
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let mayRun = state.withLock { state -> Bool in
            guard !state.isStopped else { return false }
            state.process = process
            return true
        }
        guard mayRun, (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        state.withLock { $0.process = nil }
        return AndroidDeviceBridge.screenSize(fromReport: String(bytes: data.prefix(4096), encoding: .utf8) ?? "")
    }

    /// Runs one recording to its end and hands its pictures on.
    /// - Returns: whether it gave at least one picture.
    private func record(size: String?) -> Bool {
        let process = Process()
        process.executableURL = adb
        process.arguments = AndroidDeviceBridge.recordingArguments(serial: serial, size: size)
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let mayRun = state.withLock { state -> Bool in
            guard !state.isStopped else { return false }
            state.process = process
            return true
        }
        guard mayRun, (try? process.run()) != nil else { return false }

        var parser = H264AnnexBParser()
        var sequence: Data?
        var picture: Data?
        var sentParameters = false
        var pictures = 0
        func take(_ unit: Data) {
            switch H264AnnexBParser.kind(of: unit) {
            case .sequenceParameters: sequence = unit
            case .pictureParameters: picture = unit
            case .slice(let isKeyframe):
                // Pictures before the parameters, or before the first keyframe, cannot be shown.
                guard sentParameters || isKeyframe, let sequence, let picture else { return }
                if !sentParameters {
                    continuation.yield(.parameters(sps: sequence, pps: picture))
                    sentParameters = true
                }
                continuation.yield(.frame(unit, isKeyframe: isKeyframe))
                pictures += 1
            case .other: break
            }
        }
        let descriptor = output.fileHandleForReading.fileDescriptor
        var chunk = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            // While a picture is being read, wait only a moment for the rest of it.
            var waiting = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, parser.hasPending ? AndroidDeviceBridge.quietMilliseconds : -1)
            if ready == 0 {
                if let unit = parser.flushPending() { take(unit) }
                continue
            }
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            let count = read(descriptor, &chunk, chunk.count)
            if count < 0, errno == EINTR { continue }
            if count <= 0 { break }
            for unit in parser.append(Data(chunk[0..<count])) { take(unit) }
        }
        for unit in parser.finish() { take(unit) }
        process.waitUntilExit()
        state.withLock { $0.process = nil }
        return pictures > 0
    }
}

/// The shells of the devices that take input: one `adb -s <serial> shell` each, opened when the first
/// input is sent and kept, with the `input` commands written to it line by line. The device runs them in
/// the order they were written.
///
/// `@unchecked Sendable`: every shell is created, written to and closed behind the lock.
private final class InputShells: @unchecked Sendable {
    private struct Shell {
        var process: Process
        var input: FileHandle
    }

    private let shells = OSAllocatedUnfairLock(initialState: [String: Shell]())

    /// Writes one command line to a device's shell; a shell that is gone is opened once more.
    func write(_ command: String, to serial: String, adb: URL, environment: [String: String]) {
        let line = Array((command + "\n").utf8)
        shells.withLock { shells in
            for _ in 0..<2 {
                if shells[serial]?.process.isRunning != true {
                    shells[serial] = Self.open(serial: serial, adb: adb, environment: environment)
                }
                guard let shell = shells[serial] else { return }
                if Self.write(line, to: shell.input.fileDescriptor) { return }
                Self.end(shell)
                shells[serial] = nil
            }
        }
    }

    /// Ends a device's shell.
    func close(_ serial: String) {
        let shell = shells.withLock { $0.removeValue(forKey: serial) }
        if let shell { Self.end(shell) }
    }

    private static func open(serial: String, adb: URL, environment: [String: String]) -> Shell? {
        let process = Process()
        process.executableURL = adb
        process.arguments = ["-s", serial, "shell"]
        process.environment = environment
        let input = Pipe()
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        // A shell that died must answer a write with an error, not with a signal that ends the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return nil }
        return Shell(process: process, input: input.fileHandleForWriting)
    }

    private static func write(_ bytes: [UInt8], to descriptor: Int32) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if written < 0, errno == EINTR { continue }
            if written <= 0 { return false }
            offset += written
        }
        return true
    }

    /// Lets the shell finish what was written to it, then leave: a touch that was just sent still reaches
    /// the device. A shell that does not leave by itself is ended a moment later.
    private static func end(_ shell: Shell) {
        _ = write(Array("exit\n".utf8), to: shell.input.fileDescriptor)
        try? shell.input.close()
        let process = shell.process
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            if process.isRunning { process.terminate() }
        }
    }
}
