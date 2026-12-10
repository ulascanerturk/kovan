import AppKit
import SwiftTerm

// F0-TERM-01 spike — SwiftTerm behind Kovan's own PTY, rendered with Metal.
//
//   TermSpike gen --kind ascii|ansi|utf8 --megabytes 100 --file PATH
//   TermSpike throughput --file PATH [--io own|swiftterm] [--renderer metal|cg] [--repeat 3]
//   TermSpike latency [--child cat|zsh] [--keys 300] [--inject event|send] [--renderer metal|cg]
//   TermSpike idle [--seconds 10]
//   TermSpike memory [--sessions 10]
//   TermSpike interactive
//
// Every benchmark prints `RESULT {json}` lines and exits.

struct Options: Sendable {
    var mode = "interactive"
    var renderer = "metal"
    var io = "own"
    var file = ""
    var child = "cat"
    var inject = "event"
    var kind = "ascii"
    var keys = 300
    var megabytes = 100
    var sessions = 10
    var repeatCount = 3
    var seconds = 10.0
    var lingerMicros = 100
    var feed = true
    var boost = false
    var spacingMin = 60
    var spacingMax = 160
    var screen = "fast"

    static func parse(_ arguments: [String]) -> Options {
        var options = Options()
        var index = 0
        if let first = arguments.first, !first.hasPrefix("--") {
            options.mode = first
            index = 1
        }
        while index + 1 < arguments.count {
            let value = arguments[index + 1]
            switch arguments[index] {
            case "--renderer": options.renderer = value
            case "--io": options.io = value
            case "--file": options.file = value
            case "--child": options.child = value
            case "--inject": options.inject = value
            case "--kind": options.kind = value
            case "--keys": options.keys = Int(value) ?? options.keys
            case "--megabytes": options.megabytes = Int(value) ?? options.megabytes
            case "--sessions": options.sessions = Int(value) ?? options.sessions
            case "--repeat": options.repeatCount = Int(value) ?? options.repeatCount
            case "--linger": options.lingerMicros = Int(value) ?? options.lingerMicros
            case "--spacing-min": options.spacingMin = Int(value) ?? options.spacingMin
            case "--spacing-max": options.spacingMax = Int(value) ?? options.spacingMax
            case "--screen": options.screen = value
            case "--boost": options.boost = value == "on"
            case "--feed": options.feed = value != "off"
            case "--seconds": options.seconds = Double(value) ?? options.seconds
            default: break
            }
            index += 2
        }
        return options
    }
}

/// A value written on one thread and read on another, guarded by a lock.
final class LockedValue<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func get() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock()
        value = newValue
        lock.unlock()
    }
}

@MainActor
final class SpikeApp: NSObject, NSApplicationDelegate, TerminalViewDelegate {
    private let options: Options
    private let probe = Probe()
    private let ioQueue = DispatchQueue(label: "kovan.spike.pty-io", qos: .userInteractive)
    private var window: NSWindow!
    private var terminalView: TerminalView!
    private var pty: PTYSession?
    private var sendAt: UInt64 = 0
    private var expectedTitle = ""
    private var titleWaiter: CheckedContinuation<Void, Never>?
    private let processExitAt = LockedValue<UInt64>(0)
    private var activity: NSObjectProtocol?
    private var localDelegate: LocalProcessDelegateAdapter?

    init(options: Options) {
        self.options = options
    }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        // NFR-01 is defined for a 120 Hz display: use the fastest screen that is attached.
        let fastest = NSScreen.screens.max { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }
        let slowest = NSScreen.screens.min { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }
        let screen = (options.screen == "slow" ? slowest : fastest) ?? NSScreen.main!
        // With the `screen:` initializer the content rectangle is relative to that screen.
        let contentRect = NSRect(x: 80, y: 160, width: 1000, height: 640)
        window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        window.title = "Kovan spike — \(options.mode) (\(options.renderer), io=\(options.io))"

        let bounds = window.contentView!.bounds
        if options.io == "swiftterm" {
            let localView = LocalProcessTerminalView(frame: bounds)
            let adapter = LocalProcessDelegateAdapter(
                onTitle: { [weak self] in self?.titleChanged($0) },
                onExit: { [weak self] in self?.localProcessExited() }
            )
            localDelegate = adapter
            localView.processDelegate = adapter
            terminalView = localView
        } else {
            terminalView = TerminalView(frame: bounds)
            terminalView.terminalDelegate = self
        }
        terminalView.autoresizingMask = [.width, .height]
        terminalView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        window.contentView!.addSubview(terminalView)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if options.renderer == "metal" {
            do {
                try terminalView.setUseMetal(true)
            } catch {
                print("METAL UNAVAILABLE: \(error)")
                exit(1)
            }
        }
        terminalView.changeScrollback(10_000)

        let probe = probe
        TerminalView.onFramePresented = { probe.notePresent() }

        if options.mode != "idle" && options.mode != "interactive" {
            // App Nap would slow an inactive benchmark window after a while.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical],
                reason: "terminal benchmark"
            )
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            self.window.makeFirstResponder(self.terminalView)
            self.emitEnvironment()
            switch self.options.mode {
            case "throughput": await self.runThroughput()
            case "latency": await self.runLatency()
            case "idle": await self.runIdle()
            case "memory": await self.runMemory()
            default:
                self.spawnShell(login: true)
                return
            }
            self.pty?.terminate()
            fflush(stdout)
            exit(0)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func emitEnvironment() {
        let dimensions = terminalView.terminalDimensions
        emitResult(
            "environment",
            [
                "mode": options.mode,
                "renderer_requested": options.renderer,
                "metal_active": terminalView.isUsingMetalRenderer,
                "io": options.io,
                "cols": dimensions.cols,
                "rows": dimensions.rows,
                "screen_max_fps": window.screen?.maximumFramesPerSecond ?? 0,
                "backing_scale": Double(window.backingScaleFactor),
                "window_visible": window.occlusionState.contains(.visible),
            ]
        )
    }

    // MARK: - Child processes

    private func childEnvironment(home: String) -> [String: String] {
        [
            "TERM": "xterm-256color",
            "LANG": "en_US.UTF-8",
            "HOME": home,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "PS1": "$ ",
        ]
    }

    private func spawnOwn(executable: String, arguments: [String], home: String, onExit: @escaping @Sendable () -> Void) {
        let dimensions = terminalView.terminalDimensions
        let sender = terminalView.feedSender
        let probe = probe
        let feed = options.feed
        let boost = options.boost
        do {
            pty = try PTYSession(
                executable: executable,
                arguments: arguments,
                environment: childEnvironment(home: home),
                workingDirectory: home,
                cols: UInt16(dimensions.cols),
                rows: UInt16(dimensions.rows),
                ioQueue: ioQueue,
                lingerNanos: UInt64(options.lingerMicros) * 1000,
                onData: { bytes in
                    probe.noteData(bytes.count)
                    if feed { sender.feed(byteArray: bytes[...]) }
                    if boost && bytes.count <= 256 {
                        // Interactive-sized output: draw now instead of at the next display tick.
                        Task { @MainActor [weak self] in self?.terminalView.drawMetalFrameNow() }
                    }
                },
                onExit: { _ in onExit() }
            )
        } catch {
            print("SPAWN FAILED: \(error)")
            exit(1)
        }
    }

    private func spawnShell(login: Bool) {
        if login {
            let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
            var environment = ProcessInfo.processInfo.environment
            environment["TERM"] = "xterm-256color"
            let dimensions = terminalView.terminalDimensions
            let sender = terminalView.feedSender
            pty = try? PTYSession(
                executable: shell,
                arguments: ["-l"],
                environment: environment,
                workingDirectory: NSHomeDirectory(),
                cols: UInt16(dimensions.cols),
                rows: UInt16(dimensions.rows),
                ioQueue: ioQueue,
                onData: { sender.feed(byteArray: $0[...]) },
                onExit: { _ in DispatchQueue.main.async { exit(0) } }
            )
        } else {
            // `-f`: no user start-up files, so the benchmark never reads the real home configuration.
            spawnOwn(executable: "/bin/zsh", arguments: ["-f"], home: NSTemporaryDirectory(), onExit: {})
        }
    }

    // MARK: - Waiting helpers

    private func waitForTitle(_ title: String, timeoutSeconds: Double = 120) async {
        expectedTitle = title
        let timeout = Task { @MainActor in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            if !Task.isCancelled, self.expectedTitle == title {
                print("TIMEOUT waiting for \(title)")
                self.titleWaiter?.resume()
                self.titleWaiter = nil
            }
        }
        await withCheckedContinuation { titleWaiter = $0 }
        timeout.cancel()
        expectedTitle = ""
    }

    private func titleChanged(_ title: String) {
        guard !expectedTitle.isEmpty, title == expectedTitle else { return }
        titleWaiter?.resume()
        titleWaiter = nil
    }

    /// Waits until no new frame has completed for 150 ms; returns the time of the last one.
    private func settle() async -> UInt64 {
        var last = probe.snapshot().lastPresent
        while true {
            try? await Task.sleep(for: .milliseconds(150))
            let current = probe.snapshot().lastPresent
            if current == last { return current }
            last = current
        }
    }

    // MARK: - NFR-06: throughput

    private func runThroughput() async {
        let path = options.file
        guard let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int, size > 0 else {
            print("MISSING --file \(path)")
            exit(2)
        }
        let megabytes = Double(size) / 1_048_576
        let sender = terminalView.feedSender

        // Run 0 warms the glyph atlas and the page cache; it is reported but marked.
        for run in 0...options.repeatCount {
            sender.feed(text: "\u{1b}c")
            try? await Task.sleep(for: .milliseconds(400))
            probe.reset()
            terminalView.resetDiagnostics()
            processExitAt.set(0)
            let sentinel = "KOVAN-DONE-\(run)"
            let exitAt = processExitAt

            let start = nowNanos()
            if let localView = terminalView as? LocalProcessTerminalView {
                localView.startProcess(executable: "/bin/cat", args: [path], environment: nil, execName: nil)
            } else {
                spawnOwn(executable: "/bin/cat", arguments: [path], home: NSTemporaryDirectory()) {
                    exitAt.set(nowNanos())
                    sender.feed(text: "\u{1b}]2;\(sentinel)\u{07}")
                }
            }
            await waitForTitle(sentinel)
            let parsedAt = nowNanos()
            _ = await settle()
            // The frame that carries the final content: the first one completed
            // after the parser reached the end marker (later frames are cursor blinks).
            let lastFrameAt = probe.firstPresent(after: processExitAt.get()) ?? parsedAt

            let diagnostics = terminalView.diagnostics
            let eofSeconds = Double(processExitAt.get() &- start) / 1e9
            let parsedSeconds = Double(parsedAt &- start) / 1e9
            let frameSeconds = Double(lastFrameAt &- start) / 1e9
            emitResult(
                "throughput",
                [
                    "run": run,
                    "warmup": run == 0,
                    "megabytes": megabytes,
                    "kind": (path as NSString).lastPathComponent,
                    "io": options.io,
                    "linger_us": options.lingerMicros,
                    "feed": options.feed,
                    "pty_batches": probe.batchCount(),
                    "seconds_to_eof": eofSeconds,
                    "seconds_to_parsed": parsedSeconds,
                    "seconds_to_last_frame": frameSeconds,
                    "mib_per_second": megabytes / parsedSeconds,
                    "bytes_fed": diagnostics.bytesFed,
                    "batches": diagnostics.batches,
                    "frames": diagnostics.frames,
                    "renders": diagnostics.renders,
                    "render_loop_frames": diagnostics.renderLoopFrames,
                ]
            )
            pty = nil
        }
    }

    // MARK: - NFR-01: keystroke → frame

    private func runLatency() async {
        if options.child == "zsh" {
            spawnShell(login: false)
        } else {
            // `cat` on a canonical-mode terminal: the kernel echoes each key at once,
            // so the round trip is PTY write → echo → read → parse → frame.
            spawnOwn(executable: "/bin/cat", arguments: [], home: NSTemporaryDirectory(), onExit: {})
        }
        try? await Task.sleep(for: .milliseconds(1500))
        window.makeFirstResponder(terminalView)

        let keys: [(String, UInt16)] = [("a", 0), ("s", 1), ("d", 2), ("f", 3)]
        var total: [Double] = []
        var keyToSend: [Double] = []
        var sendToRead: [Double] = []
        var readToFrame: [Double] = []
        var missed = 0

        for index in 0..<options.keys {
            if index % 60 == 59 {
                pty?.write([13])
                try? await Task.sleep(for: .milliseconds(200))
            }
            let key = keys[index % keys.count]
            probe.armKey()
            sendAt = 0
            let start = nowNanos()
            inject(characters: key.0, keyCode: key.1)
            // Random spacing samples every phase of the display refresh.
            try? await Task.sleep(for: .milliseconds(Int.random(in: options.spacingMin...options.spacingMax)))

            let times = probe.keyTimes()
            guard sendAt != 0, times.read != 0, times.present != 0 else {
                missed += 1
                continue
            }
            total.append(millis(times.present - start))
            keyToSend.append(millis(sendAt - start))
            sendToRead.append(millis(times.read - sendAt))
            readToFrame.append(millis(times.present - times.read))
        }

        let diagnostics = terminalView.diagnostics
        emitResult(
            "latency",
            [
                "child": options.child,
                "inject": options.inject,
                "boost": options.boost,
                "spacing_ms": "\(options.spacingMin)-\(options.spacingMax)",
                "raw_key_to_frame_ms": total.map { ($0 * 100).rounded() / 100 },
                "samples": total.count,
                "missed": missed,
                "key_to_frame": Distribution(total).fields,
                "key_to_pty_write": Distribution(keyToSend).fields,
                "pty_write_to_echo_read": Distribution(sendToRead).fields,
                "echo_read_to_frame": Distribution(readToFrame).fields,
                "immediate_ticks": diagnostics.immediateTicks,
                "frames": diagnostics.frames,
                "render_loop_frames": diagnostics.renderLoopFrames,
            ]
        )
    }

    private func inject(characters: String, keyCode: UInt16) {
        if options.inject == "send" {
            terminalView.send(txt: characters)
            return
        }
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            )
        else { return }
        window.sendEvent(event)
    }

    // MARK: - NFR-07: idle CPU

    private func runIdle() async {
        spawnShell(login: false)
        try? await Task.sleep(for: .seconds(2))
        for phase in ["visible", "miniaturized"] {
            if phase == "miniaturized" {
                window.miniaturize(nil)
                try? await Task.sleep(for: .seconds(2))
            }
            terminalView.resetDiagnostics()
            let cpuStart = processCPUSeconds()
            let start = nowNanos()
            try? await Task.sleep(for: .seconds(options.seconds))
            let elapsed = Double(nowNanos() - start) / 1e9
            let diagnostics = terminalView.diagnostics
            emitResult(
                "idle",
                [
                    "phase": phase,
                    "seconds": elapsed,
                    "cpu_percent": (processCPUSeconds() - cpuStart) / elapsed * 100,
                    "ticks": diagnostics.ticks,
                    "frames": diagnostics.frames,
                    "renders": diagnostics.renders,
                    "footprint_mb": Double(physicalFootprintBytes()) / 1_048_576,
                ]
            )
        }
    }

    // MARK: - NFR-05: memory per idle session

    private func runMemory() async {
        try? await Task.sleep(for: .seconds(1))
        let baseline = physicalFootprintBytes()

        var payload = [UInt8]()
        let line = Array(String(repeating: "kovan scrollback line 0123456789 abcdefghij ", count: 2).prefix(79).utf8) + [13, 10]
        for _ in 0..<12_000 { payload.append(contentsOf: line) }

        var views: [TerminalView] = []
        for _ in 0..<options.sessions {
            let view = TerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            view.changeScrollback(10_000)
            view.feed(byteArray: payload[...])
            views.append(view)
        }
        try? await Task.sleep(for: .seconds(3))
        let after = physicalFootprintBytes()
        let fed = views.map { $0.diagnostics.bytesFed }.reduce(0, +)
        emitResult(
            "memory",
            [
                "sessions": options.sessions,
                "scrollback_lines": 10_000,
                "baseline_mb": Double(baseline) / 1_048_576,
                "after_mb": Double(after) / 1_048_576,
                "per_session_mb": Double(after &- baseline) / 1_048_576 / Double(options.sessions),
                "bytes_fed_total": fed,
            ]
        )
        withExtendedLifetime(views) {}
    }

    // MARK: - TerminalViewDelegate

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        pty?.resize(cols: UInt16(newCols), rows: UInt16(newRows))
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        titleChanged(title)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        sendAt = nowNanos()
        pty?.write(Array(data))
    }

    func scrolled(source: TerminalView, position: Double) {}

    func bell(source: TerminalView) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    // MARK: - io=swiftterm

    private func localProcessExited() {
        processExitAt.set(nowNanos())
        guard !expectedTitle.isEmpty else { return }
        terminalView.feedSender.feed(text: "\u{1b}]2;\(expectedTitle)\u{07}")
    }
}

/// Forwards the two callbacks the spike needs from SwiftTerm's own process host.
/// A separate type: one class cannot adopt both delegate protocols, their default
/// implementations collide.
@MainActor
final class LocalProcessDelegateAdapter: LocalProcessTerminalViewDelegate {
    private let onTitle: (String) -> Void
    private let onExit: () -> Void

    init(onTitle: @escaping (String) -> Void, onExit: @escaping () -> Void) {
        self.onTitle = onTitle
        self.onExit = onExit
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        onTitle(title)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        onExit()
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        print("SWIFTTERM PROCESS FAILED: \(error)")
        exit(1)
    }
}

let options = Options.parse(Array(CommandLine.arguments.dropFirst()))
if options.mode == "gen" {
    do {
        try generateWorkload(kind: options.kind, megabytes: options.megabytes, to: options.file)
        exit(0)
    } catch {
        print("GEN FAILED: \(error)")
        exit(1)
    }
}

let application = NSApplication.shared
let delegate = SpikeApp(options: options)
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
