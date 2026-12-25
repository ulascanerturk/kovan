import AppKit
import KovanCore
import KovanTerminal
import KovanUI

/// Measures the running app from the inside (ADR-0037): what a script cannot see from outside. Only an
/// unbundled build does it, and only when the environment asks; `scripts/perf.py` starts it and reads the result.
///
/// - `KOVAN_MEASURE=<step>[,<step>…]`: the measurements, in this order (``Step``). They use the tabs that
///   `KOVAN_AUTOSTART_SHELLS` opens.
/// - `KOVAN_MEASURE_OUT=<file>`: where the result goes, as JSON; written once, after the last step.
/// - `KOVAN_MEASURE_FILES=<directory>`: the files the output steps print.
struct PerformanceProbe {
    /// One measurement.
    enum Step: Equatable {
        /// NFR-07: CPU time of the app while nothing happens in any tab.
        case idle
        /// NFR-01: from a key press to the finished frame with its echo, at typing speed.
        case typing
        /// The same with keys that follow each other as fast as a held key repeats.
        case fastTyping
        /// NFR-06: printing `<directory>/<name>`, from the command to the last frame.
        case output(String)
        /// NFR-04: how often the main thread keeps the display's pace while ten tabs print.
        case scale

        init?(_ name: Substring) {
            switch name {
            case "idle": self = .idle
            case "typing": self = .typing
            case "fast-typing": self = .fastTyping
            case "scale": self = .scale
            default:
                guard name.hasPrefix("output:"), !name.contains("/"), name.count > 7 else { return nil }
                self = .output(String(name.dropFirst(7)))
            }
        }
    }

    let steps: [Step]
    let output: URL
    let files: URL
    let recorder = FrameRecorder()

    /// What the environment asks for; nil in a normal launch. An unknown step is left out, and the reader of
    /// the result misses it.
    init?(environment: [String: String], isBundled: Bool) {
        guard !isBundled, let out = environment["KOVAN_MEASURE_OUT"], !out.isEmpty else { return nil }
        steps = (environment["KOVAN_MEASURE"] ?? "").split(separator: ",").compactMap(Step.init)
        guard !steps.isEmpty else { return nil }
        output = URL(fileURLWithPath: out)
        files = URL(fileURLWithPath: environment["KOVAN_MEASURE_FILES"] ?? "/var/empty", isDirectory: true)
    }

    /// The engine the measured tabs get.
    @MainActor
    func makeEngine() -> any TerminalEngine {
        MeasuringEngine(TerminalEngines.makeDefault(), recorder: recorder)
    }

    /// Runs the steps one after the other and writes the result.
    @MainActor
    func run(in model: AppModel, window: NSWindow) async {
        // Without this App Nap slows a measured window that is not the active one.
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical], reason: "Kovan measurement")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        moveToFastestScreen(window)
        TerminalEngines.observeFrames { [recorder] in recorder.noteFrame() }
        var result = MeasurementResult()
        result.displayHz = window.screen?.maximumFramesPerSecond ?? 0
        // The shells' prompts, and everything a launch leaves to do.
        try? await Task.sleep(for: .seconds(3))
        for step in steps {
            guard let session = model.sessions.activeSession else { break }
            let run = MeasurementRun(recorder: recorder, session: session, window: window)
            switch step {
            case .idle: result.idleCPUPercent = await run.idle()
            case .typing: result.typing = await run.keys(count: 120, spacing: 60...140)
            case .fastTyping: result.fastTyping = await run.keys(count: 200, spacing: 15...45)
            case .output(let name):
                result.output[name] = await run.output(of: files.appendingPathComponent(name), times: 3)
            case .scale:
                let others = model.sessions.sessions.values.filter { $0.id != session.id }.prefix(9)
                result.scaleFramesPerSecond = await run.pace(
                    whilePrinting: [session] + others, text: files.appendingPathComponent("scale"))
                result.scaleSessions = model.sessions.sessions.values.count { $0.process != nil }
            }
            // A covered window draws nothing, and the numbers would look like a fault of the app.
            if !window.occlusionState.contains(.visible) { result.windowWasCovered = true }
        }
        result.frames = recorder.frames
        TerminalEngines.observeFrames(nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try? encoder.encode(result).write(to: output, options: .atomic)
    }

    /// NFR-01 and NFR-04 are about a 120 Hz display; where one is attached the window goes there.
    @MainActor
    private func moveToFastestScreen(_ window: NSWindow) {
        guard let screen = NSScreen.screens.max(by: { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }),
            screen != window.screen
        else { return }
        window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 40, y: screen.visibleFrame.minY + 40))
    }
}

/// What a measuring run found. A value that could not be measured is absent.
struct MeasurementResult: Codable {
    var displayHz = 0
    var frames = 0
    /// Whether the window was covered at the end of a step.
    var windowWasCovered = false
    var idleCPUPercent: Double?
    /// Milliseconds per key.
    var typing: [Double]?
    var fastTyping: [Double]?
    /// Seconds per run, by file name.
    var output: [String: [Double]] = [:]
    var scaleFramesPerSecond: Double?
    var scaleSessions: Int?
}

/// One step's work on the tab in front.
@MainActor
private struct MeasurementRun {
    let recorder: FrameRecorder
    let session: SessionRuntime
    let window: NSWindow

    /// The share of one core the app used during ten quiet seconds.
    func idle() async -> Double {
        let (cpu, start) = (Self.cpuSeconds(), measurementNow())
        try? await Task.sleep(for: .seconds(10))
        return (Self.cpuSeconds() - cpu) / (Double(measurementNow() - start) / 1e9) * 100
    }

    /// Presses keys in a tab where `cat` runs, so that the terminal's own echo answers. Nil when fewer than
    /// nine in ten keys were answered with a frame: such a run says nothing about the app.
    func keys(count: Int, spacing: ClosedRange<Int>) async -> [Double]? {
        type("cat\n")
        try? await Task.sleep(for: .milliseconds(500))
        session.surface.focus()
        let keys: [(String, UInt16)] = [("a", 0), ("s", 1), ("d", 2), ("f", 3)]
        var samples: [Double] = []
        for index in 0..<count {
            if index % 60 == 59 {
                type("\n")
                try? await Task.sleep(for: .milliseconds(200))
            }
            let (text, code) = keys[index % keys.count]
            recorder.arm()
            let start = measurementNow()
            press(text, code)
            // An uneven rhythm meets every phase of the display's refresh.
            try? await Task.sleep(for: .milliseconds(Int.random(in: spacing)))
            if let frame = recorder.disarm() { samples.append(Double(frame - start) / 1e6) }
        }
        type("\n\u{4}")
        try? await Task.sleep(for: .milliseconds(300))
        return samples.count * 10 >= count * 9 ? samples : nil
    }

    /// Prints a file and waits for the title the shell sets afterwards: by then everything was parsed. The first
    /// run fills the caches and does not count.
    func output(of file: URL, times: Int) async -> [Double]? {
        guard FileManager.default.isReadableFile(atPath: file.path) else { return nil }
        var samples: [Double] = []
        for run in 0...times {
            let title = "measured-\(file.lastPathComponent)-\(run)"
            let start = measurementNow()
            type("cat '\(file.path)'; printf '\\033]2;\(title)\\007'\n")
            let deadline = start + 60_000_000_000
            while session.meta.title != title {
                guard measurementNow() < deadline else { return nil }
                try? await Task.sleep(for: .milliseconds(1))
            }
            let parsed = measurementNow()
            // The prompt that follows is drawn as well; the frame after it is the one the user waits for.
            try? await Task.sleep(for: .milliseconds(400))
            let end = max(parsed, recorder.frameAfterLastFeed ?? parsed)
            if run > 0 { samples.append(Double(end - start) / 1e9) }
        }
        return samples
    }

    /// Counts the display's ticks the main thread answers in five seconds while `sessions` print `text` (20 KB
    /// every 50 ms each). It stops their loops afterwards.
    func pace(whilePrinting sessions: [SessionRuntime], text: URL) async -> Double? {
        guard let view = window.contentView, FileManager.default.isReadableFile(atPath: text.path) else { return nil }
        for session in sessions {
            session.process?.write(Array("while :; do cat '\(text.path)'; sleep 0.05; done\n".utf8))
        }
        try? await Task.sleep(for: .seconds(2))
        let ticks = DisplayTicks()
        let link = view.displayLink(target: ticks, selector: #selector(DisplayTicks.tick))
        // Without a wish the system may choose a slower pace than the display's.
        let hz = Float(window.screen?.maximumFramesPerSecond ?? 60)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: hz, maximum: hz, preferred: hz)
        link.add(to: .main, forMode: .common)
        let start = measurementNow()
        try? await Task.sleep(for: .seconds(5))
        let seconds = Double(measurementNow() - start) / 1e9
        link.invalidate()
        for session in sessions { session.process?.write([3]) }
        return ticks.total == 0 ? nil : Double(ticks.total) / seconds
    }

    private func type(_ text: String) {
        session.process?.write(Array(text.utf8))
    }

    /// A key press as AppKit delivers it, sent to the window itself: no other app ever sees it.
    private func press(_ text: String, _ code: UInt16) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
            isARepeat: false, keyCode: code)
        if let event { window.sendEvent(event) }
    }

    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }
}

/// Counts what a display link delivers on the main thread.
@MainActor
private final class DisplayTicks: NSObject {
    private(set) var total = 0

    @objc func tick() { total += 1 }
}
