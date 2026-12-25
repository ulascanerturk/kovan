import Foundation
import KovanCore
import KovanTerminal
import Testing
import os

@testable import Kovan

@Suite("Performance probe")
struct PerformanceProbeTests {
    private func probe(_ steps: String?, out: String? = "/tmp/out.json", isBundled: Bool = false) -> PerformanceProbe? {
        var environment: [String: String] = [:]
        environment["KOVAN_MEASURE"] = steps
        environment["KOVAN_MEASURE_OUT"] = out
        return PerformanceProbe(environment: environment, isBundled: isBundled)
    }

    @Test("nothing is measured unless asked, and never by the bundled app")
    func off() {
        #expect(PerformanceProbe(environment: [:], isBundled: false) == nil)
        #expect(probe("idle", out: nil) == nil)
        #expect(probe(nil) == nil)
        #expect(probe("nonsense") == nil)
        #expect(probe("idle", isBundled: true) == nil)
        #expect(probe("idle") != nil)
    }

    @Test("steps keep their order; an unknown one and a file outside the directory are left out")
    func steps() throws {
        let steps = try #require(probe("idle,typing,fast-typing,output:ascii,output:../x,output:,what,scale")).steps
        #expect(steps == [.idle, .typing, .fastTyping, .output("ascii"), .scale])
    }

    @Test("a key's frame is the first one after its echo")
    func echo() {
        let recorder = FrameRecorder()
        recorder.arm()
        recorder.noteFrame(at: 10)  // the cursor
        recorder.noteFeed(at: 20)
        recorder.noteFrame(at: 30)
        recorder.noteFeed(at: 40)
        recorder.noteFrame(at: 50)
        #expect(recorder.disarm() == 30)
        #expect(recorder.frames == 3)
    }

    @Test("a key without an echo, or without a frame after it, has none; output between keys does not count")
    func noEcho() {
        let recorder = FrameRecorder()
        recorder.noteFeed(at: 1)
        recorder.arm()
        recorder.noteFrame(at: 2)
        #expect(recorder.disarm() == nil)
        recorder.noteFeed(at: 3)
        recorder.arm()
        #expect(recorder.disarm() == nil)
    }

    @Test("the last frame of printed output is the first one after its last batch")
    func lastFrame() {
        let recorder = FrameRecorder()
        recorder.noteFeed(at: 1)
        recorder.noteFrame(at: 2)
        recorder.noteFeed(at: 3)
        #expect(recorder.frameAfterLastFeed == nil)
        recorder.noteFrame(at: 4)
        recorder.noteFrame(at: 5)
        #expect(recorder.frameAfterLastFeed == 4)
        #expect(recorder.lastFeed == 3)
    }

    @Test("the measuring engine passes output, input and its surface on")
    @MainActor
    func engine() async throws {
        let recorder = FrameRecorder()
        let inner = TerminalEngines.makeDefault(forCapture: true)
        let engine = MeasuringEngine(inner, recorder: recorder)
        #expect(engine.makeSurface() === inner.makeSurface())
        engine.feed(Array("merhaba\r\n".utf8))
        #expect(recorder.lastFeed > 0)
        for _ in 0..<100 where await engine.bufferText(lastLines: 5).isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await engine.bufferText(lastLines: 5) == ["merhaba"])
        #expect(engine.encodePaste("a") == [97])

        // The answer to a query arrives at the handler that was set on the wrapper.
        let answered = OSAllocatedUnfairLock(initialState: [UInt8]())
        engine.setInputHandler { bytes in answered.withLock { $0 += bytes } }
        engine.feed(Array("\u{1b}[6n".utf8))
        for _ in 0..<100 where answered.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(answered.withLock { $0.last } == UInt8(ascii: "R"))
    }
}
