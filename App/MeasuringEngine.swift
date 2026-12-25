import Foundation
import KovanCore
import KovanTerminal
import os

/// Nanoseconds of the clock the measurements use; it stands still while the Mac sleeps.
func measurementNow() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

/// When output reached the engine and when frames were finished, shared by the PTY queue, the Metal thread
/// and the main actor.
final class FrameRecorder: Sendable {
    private struct State {
        var frames = 0
        var lastFeed: UInt64 = 0
        var lastFrame: UInt64 = 0
        /// The first frame finished after the last output.
        var frameAfterFeed: UInt64?
        var isArmed = false
        var echo: UInt64?
        var echoFrame: UInt64?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// How many frames were finished so far.
    var frames: Int { state.withLock { $0.frames } }

    /// When the engine was last given output.
    var lastFeed: UInt64 { state.withLock { $0.lastFeed } }

    /// The first frame finished after the last output, once there is one.
    var frameAfterLastFeed: UInt64? { state.withLock { $0.frameAfterFeed } }

    /// Output is about to be handed to an engine.
    func noteFeed(at time: UInt64 = measurementNow()) {
        state.withLock {
            $0.lastFeed = time
            $0.frameAfterFeed = nil
            if $0.isArmed, $0.echo == nil { $0.echo = time }
        }
    }

    /// A frame was finished.
    func noteFrame(at time: UInt64 = measurementNow()) {
        state.withLock {
            $0.frames += 1
            $0.lastFrame = time
            if $0.lastFeed != 0, $0.frameAfterFeed == nil { $0.frameAfterFeed = time }
            // Only a frame after the echo can carry it; one before it is the cursor's.
            if $0.echo != nil, $0.echoFrame == nil { $0.echoFrame = time }
        }
    }

    /// A key is about to be pressed: the next output is its echo.
    func arm() {
        state.withLock { ($0.isArmed, $0.echo, $0.echoFrame) = (true, nil, nil) }
    }

    /// The frame that carried the echo of the last key; nil when there was no echo or no frame.
    func disarm() -> UInt64? {
        state.withLock {
            $0.isArmed = false
            return $0.echoFrame
        }
    }
}

/// An engine that notes when output reaches it and passes everything on. Used by measuring runs only, so that
/// the app's own path stays free of measuring code (ADR-0037).
final class MeasuringEngine: TerminalEngine {
    private let engine: any TerminalEngine
    private let recorder: FrameRecorder

    init(_ engine: any TerminalEngine, recorder: FrameRecorder) {
        self.engine = engine
        self.recorder = recorder
    }

    var signals: AsyncStream<TerminalSignal> { engine.signals }

    var sizeChanges: AsyncStream<TerminalSize> { engine.sizeChanges }

    func feed(_ bytes: [UInt8]) {
        recorder.noteFeed()
        engine.feed(bytes)
    }

    func setInputHandler(_ handler: @escaping @Sendable ([UInt8]) -> Void) { engine.setInputHandler(handler) }

    @MainActor
    func encodePaste(_ text: String) -> [UInt8] { engine.encodePaste(text) }

    func snapshot(rows: Range<Int>) async -> GridSnapshot { await engine.snapshot(rows: rows) }

    func bufferText(lastLines: Int) async -> [String] { await engine.bufferText(lastLines: lastLines) }

    @MainActor
    func makeSurface() -> any TerminalSurface { engine.makeSurface() }
}
