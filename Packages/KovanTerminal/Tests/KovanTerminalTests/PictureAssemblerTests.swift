import Foundation
import KovanCore
import Testing
import os

@testable import KovanTerminal

/// What the stand-in decoders of a test did, shared between them.
final class VerifierLog: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (made: 0, decoded: [Data](), refused: 0))

    var made: Int { state.withLock { $0.made } }
    var decoded: [Data] { state.withLock { $0.decoded } }
    var refused: Int { state.withLock { $0.refused } }

    func noteMade() { state.withLock { $0.made += 1 } }
    func noteDecoded(_ unit: Data) { state.withLock { $0.decoded.append(unit) } }
    func noteRefused() { state.withLock { $0.refused += 1 } }
}

/// A stand-in decoder: a picture is whole when it ends in `0xEE`. Like the real one, it refuses
/// everything after the first picture it refused.
struct MarkerVerifier: PictureVerifying {
    static let end: UInt8 = 0xEE
    let log: VerifierLog
    /// Takes every picture, whole or not: a decoder that cannot tell.
    var takesAnything = false
    private var isSpoiled = false

    init(log: VerifierLog, takesAnything: Bool = false) {
        self.log = log
        self.takesAnything = takesAnything
        log.noteMade()
    }

    mutating func accepts(_ unit: Data) -> Bool {
        guard !isSpoiled, takesAnything || unit.last == Self.end else {
            isSpoiled = true
            log.noteRefused()
            return false
        }
        log.noteDecoded(unit)
        return true
    }
}

@Suite("Picture assembler")
struct PictureAssemblerTests {
    private static let start: [UInt8] = [0, 0, 0, 1]
    private static let sps: [UInt8] = [0x67, 0x42, 0x00, 0x1F, 0xAA]
    private static let pps: [UInt8] = [0x68, 0xCE, 0x3C, 0x80]
    private static let key: [UInt8] = [0x65, 0x88, 0x84, 0x33, MarkerVerifier.end]
    private static let head: [UInt8] = start + sps + start + pps + start + key

    /// A later picture: `0x41`, some bytes that say which one it is, and the end marker.
    private static func delta(_ number: UInt8) -> [UInt8] { [0x41, 0x9A, number, 0x10, 0x20, MarkerVerifier.end] }

    private func assembler(_ log: VerifierLog, takesAnything: Bool = false) -> PictureAssembler {
        PictureAssembler { _, _ in MarkerVerifier(log: log, takesAnything: takesAnything) }
    }

    private let parameters = PictureAssembler.Output.parameters(sps: Data(sps), pps: Data(pps))
    private let keyframe = PictureAssembler.Output.frame(Data(key), isKeyframe: true)

    private func frame(_ number: UInt8) -> PictureAssembler.Output {
        .frame(Data(Self.delta(number)), isKeyframe: false)
    }

    /// Lets the assembler do all the work it has, as the quiet moments of a recording would.
    private func settle(_ assembler: inout PictureAssembler) {
        for _ in 0..<10_000 where assembler.hasWork { assembler.work(limit: 4) }
    }

    @Test("the first picture of a screen that does not change is handed out when the stream goes quiet")
    func firstPicture() {
        let log = VerifierLog()
        var assembler = assembler(log)
        #expect(!assembler.awaitsQuiet && !assembler.hasWork)
        #expect(assembler.append(Data(Self.head)).isEmpty, "nothing ends a picture but the next one")
        #expect(assembler.awaitsQuiet)
        #expect(assembler.quiet() == [parameters, keyframe])
        #expect(!assembler.awaitsQuiet && assembler.quiet().isEmpty)
        #expect(assembler.pictures == 1 && !assembler.isBroken)
        // The next picture begins: the first one is not handed out a second time.
        #expect(assembler.append(Data(Self.start + Self.delta(1) + Self.start)) == [frame(1)])
        #expect(assembler.pictures == 2)
    }

    @Test("a picture that is whole is handed out early; the decoder that tried it has it already")
    func wholeAtQuiet() {
        let log = VerifierLog()
        var assembler = assembler(log)
        _ = assembler.append(Data(Self.head))
        _ = assembler.quiet()
        #expect(!assembler.hasWork, "the decoder that tried the keyframe is in step")
        #expect(assembler.append(Data(Self.start + Self.delta(1))).isEmpty)
        #expect(assembler.quiet() == [frame(1)])
        #expect(assembler.append(Data(Self.start + Self.delta(2))).isEmpty)
        #expect(assembler.quiet() == [frame(2)])
        #expect(log.decoded == [Data(Self.key), Data(Self.delta(1)), Data(Self.delta(2))], "each one decoded once")
        #expect(log.made == 1 && log.refused == 0)
    }

    @Test("handing out a picture never decodes: the decoder is brought in step in the quiet moments")
    func upkeepIsWork() {
        let log = VerifierLog()
        var assembler = assembler(log)
        let stream = Self.head + Self.start + Self.delta(1) + Self.start + Self.delta(2) + Self.start
        #expect(assembler.append(Data(stream)) == [parameters, keyframe, frame(1), frame(2)])
        #expect(log.made == 0 && log.decoded.isEmpty, "three pictures handed out, nothing decoded for it")
        #expect(assembler.hasWork)

        // Until the decoder is in step the next picture is not tried.
        _ = assembler.append(Data(Self.delta(3)))
        #expect(!assembler.awaitsQuiet && assembler.quiet().isEmpty)
        assembler.work(limit: 2)
        #expect(log.made == 1 && log.decoded.isEmpty, "first a decoder is made")
        assembler.work(limit: 2)
        #expect(log.decoded.count == 2 && assembler.hasWork, "then a few pictures at a time")
        assembler.work(limit: 2)
        #expect(log.decoded == [Data(Self.key), Data(Self.delta(1)), Data(Self.delta(2))] && !assembler.hasWork)
        #expect(assembler.awaitsQuiet)
        #expect(assembler.quiet() == [frame(3)])
    }

    @Test("a picture that is still arriving is not handed out: it waits, and a new decoder is brought in step")
    func partialAtQuiet() {
        let log = VerifierLog()
        var assembler = assembler(log)
        _ = assembler.append(Data(Self.head + Self.start + Self.delta(1) + Self.start + Self.delta(2) + Self.start))
        settle(&assembler)
        let whole = Self.delta(3)
        #expect(assembler.append(Data(whole[0..<3])).isEmpty)
        #expect(assembler.awaitsQuiet)
        #expect(assembler.quiet().isEmpty, "three of its six bytes are not a picture")
        #expect(log.refused == 1)
        #expect(!assembler.awaitsQuiet, "not tried again until it grew")
        #expect(assembler.hasWork, "the decoder that refused is of no use any more")
        let before = log.decoded.count

        // The rest arrives while the new decoder is not in step yet: nothing is tried, nothing waits.
        #expect(assembler.append(Data(whole[3...])).isEmpty)
        #expect(!assembler.awaitsQuiet && assembler.quiet().isEmpty)
        settle(&assembler)
        #expect(log.made == 2)
        #expect(
            Array(log.decoded.dropFirst(before)) == [Data(Self.key), Data(Self.delta(1)), Data(Self.delta(2))],
            "the new one decoded the pictures since the last keyframe again")

        // Now the picture, which is whole by now, is tried and handed out.
        #expect(assembler.awaitsQuiet)
        #expect(assembler.quiet() == [frame(3)])
        #expect(!assembler.isBroken && assembler.pictures == 4)
        #expect(assembler.append(Data(Self.start + Self.delta(4) + Self.start)) == [frame(4)])
    }

    @Test("a picture that was refused is handed out once, when the next one begins")
    func partialThenNext() {
        let log = VerifierLog()
        var assembler = assembler(log)
        _ = assembler.append(Data(Self.head + Self.start))
        settle(&assembler)
        let whole = Self.delta(1)
        _ = assembler.append(Data(whole[0..<2]))
        #expect(assembler.quiet().isEmpty && log.refused == 1)
        #expect(assembler.append(Data(whole[2...] + Self.start + Self.delta(2))) == [frame(1)])
        #expect(assembler.hasWork && !assembler.awaitsQuiet)
        // The picture handed out meanwhile is one the new decoder has to decode too.
        settle(&assembler)
        #expect(Array(log.decoded.suffix(2)) == [Data(Self.key), Data(Self.delta(1))])
        #expect(assembler.quiet() == [frame(2)], "and the next one can be tried early again")
        #expect(!assembler.isBroken)
    }

    @Test("a keyframe ends the work of bringing a decoder in step: it starts a history of its own")
    func keyframeEndsWork() {
        let log = VerifierLog()
        var assembler = assembler(log)
        _ = assembler.append(Data(Self.head + Self.start + Self.delta(1) + Self.start))
        settle(&assembler)
        _ = assembler.append(Data(Self.delta(2)[0..<2]))
        #expect(assembler.quiet().isEmpty && assembler.hasWork)
        let rest = Self.delta(2)[2...] + Self.start + Self.key + Self.start + Self.delta(3)
        #expect(assembler.append(Data(rest)) == [frame(2), keyframe])
        let before = log.decoded.count
        settle(&assembler)
        #expect(Array(log.decoded.dropFirst(before)) == [Data(Self.key)], "only the new keyframe is decoded")
        #expect(assembler.quiet() == [frame(3)])
    }

    @Test("without a decoder nothing is handed out early: a picture ends where the next one begins")
    func noVerifier() {
        var assembler = PictureAssembler { _, _ in nil }
        #expect(assembler.append(Data(Self.head)).isEmpty)
        #expect(assembler.quiet().isEmpty)
        #expect(!assembler.awaitsQuiet)
        #expect(assembler.append(Data(Self.start + Self.delta(1))) == [parameters, keyframe])
        settle(&assembler)
        #expect(!assembler.hasWork && !assembler.awaitsQuiet, "later pictures are not even tried")
        #expect(assembler.finish() == [frame(1)])
    }

    @Test("a picture handed out early that was not whole after all is noticed: the stream is broken")
    func broken() {
        let log = VerifierLog()
        var assembler = assembler(log, takesAnything: true)
        _ = assembler.append(Data(Self.head + Self.start))
        settle(&assembler)
        let whole = Self.delta(1)
        _ = assembler.append(Data(whole[0..<3]))
        #expect(assembler.quiet() == [.frame(Data(whole[0..<3]), isKeyframe: false)], "the decoder was fooled")
        #expect(!assembler.isBroken)
        _ = assembler.append(Data(whole[3...] + Self.start))
        #expect(assembler.isBroken, "its other half arrived")
    }

    @Test("pictures before the first keyframe are not handed out; new parameters are announced again")
    func keyframesAndParameters() {
        let log = VerifierLog()
        var assembler = assembler(log)
        let stream = Self.start + Self.delta(9) + Self.head + Self.start
        #expect(assembler.append(Data(stream)) == [parameters, keyframe])
        let other: [UInt8] = [0x67, 0x64, 0x00, 0x28]
        let again = Self.start + other + Self.start + Self.pps + Self.start + Self.key + Self.start
        #expect(
            assembler.append(Data(again)) == [.parameters(sps: Data(other), pps: Data(Self.pps)), keyframe])
    }

    @Test("when too many pictures followed a keyframe to decode them again, pictures are not tried early")
    func historyLimit() {
        let log = VerifierLog()
        var assembler = assembler(log)
        _ = assembler.append(Data(Self.head + Self.start))
        var stream: [UInt8] = []
        for _ in 0..<PictureAssembler.maximumHistoryPictures { stream += Self.delta(1) + Self.start }
        _ = assembler.append(Data(stream))
        _ = assembler.append(Data(Self.delta(2)))
        settle(&assembler)
        #expect(!assembler.hasWork && !assembler.awaitsQuiet)
        // The next keyframe brings them back.
        _ = assembler.append(Data(Self.start + Self.key + Self.start + Self.delta(3)))
        settle(&assembler)
        #expect(assembler.awaitsQuiet)
        #expect(assembler.quiet() == [frame(3)])
    }
}

/// The system's decoder as the verifier, on a real recording of an emulator's screen.
@Suite("Picture verifier")
struct VideoToolboxVerifierTests {
    /// SPS, PPS and one keyframe, recorded at 360×800 by `adb screenrecord`.
    private func recording() throws -> [Data] {
        let url = try #require(
            Bundle.module.url(forResource: "device-screen", withExtension: "h264", subdirectory: "Fixtures"))
        var parser = H264AnnexBParser()
        return parser.append(try Data(contentsOf: url)) + parser.finish()
    }

    @Test("a whole picture is taken; one that is cut short is refused")
    func wholeAndCut() throws {
        let units = try recording()
        var whole = try #require(VideoToolboxVerifier(sps: units[0], pps: units[1]))
        #expect(whole.accepts(units[2]))

        for fraction in [0.25, 0.5, 0.9] {
            var cut = try #require(VideoToolboxVerifier(sps: units[0], pps: units[1]))
            let part = units[2].prefix(Int(Double(units[2].count) * fraction))
            #expect(!cut.accepts(Data(part)), "\(Int(fraction * 100)) % of a picture is not a picture")
        }
        #expect(VideoToolboxVerifier(sps: Data(), pps: Data()) == nil)
    }

    @Test("the assembler with the system's decoder hands out a real picture only once it is whole")
    func assemblerWithRealDecoder() throws {
        let units = try recording()
        let start = Data([0, 0, 0, 1])
        var assembler = PictureAssembler { VideoToolboxVerifier(sps: $0, pps: $1) }
        let half = units[2].count / 2
        #expect(assembler.append(start + units[0] + start + units[1] + start + units[2].prefix(half)).isEmpty)
        #expect(assembler.awaitsQuiet)
        #expect(assembler.quiet().isEmpty, "half a keyframe")
        #expect(assembler.append(units[2].suffix(from: units[2].startIndex + half)).isEmpty)
        #expect(
            assembler.quiet() == [.parameters(sps: units[0], pps: units[1]), .frame(units[2], isKeyframe: true)])
        #expect(!assembler.isBroken && !assembler.hasWork)
    }
}
