import CoreMedia
import Foundation
import KovanCore
import VideoToolbox

/// Tells whether the bytes of a picture are all there, by decoding them after the pictures before it.
protocol PictureVerifying {
    /// Decodes one picture; false when the decoder refuses it. A decoder that refused a picture refuses
    /// the ones after it too, so a verifier that said no is thrown away.
    mutating func accepts(_ unit: Data) -> Bool
}

/// Makes a decoder for a stream with these parameter sets; nil when there is none.
typealias PictureVerifierFactory = @Sendable (_ sps: Data, _ pps: Data) -> (any PictureVerifying)?

/// Turns the bytes of a screen recording into pictures that are safe to show (ADR-0033).
///
/// A recording has no picture boundaries of its own: a picture ends where the next one begins. A screen
/// recording sends a picture only when the screen changed, so the last picture of a change would wait for
/// the next change — and its bytes arrive in pieces, with pauses of over 100 ms between them on a busy
/// emulator, so "nothing came for a while" does not mean it is whole either. Handing out a picture that
/// is not whole breaks the decoder that shows the pictures until the next keyframe, seconds later.
///
/// So a picture that seems finished is tried first: a second decoder, kept in step with the pictures
/// handed out, decodes it. If it takes the picture, the picture is whole and is handed out at once. If it
/// refuses, the picture is still arriving, and it is handed out when the next one begins. The decoder
/// that shows the pictures never sees a guess.
///
/// Keeping that second decoder in step is work: every picture handed out has to be decoded by it, and one
/// that refused a picture is of no use any more — a new one has to decode the pictures since the last
/// keyframe again, a quarter of a second when there are two hundred of them. None of it is done while a
/// picture is handed out: it is done a few pictures at a time in the moments the recording sends nothing
/// (``work(limit:)``), so reading the recording never waits for it. While the decoder is not in step,
/// pictures are not tried early.
struct PictureAssembler {
    /// What the assembler hands out.
    enum Output: Equatable {
        case parameters(sps: Data, pps: Data)
        case frame(Data, isKeyframe: Bool)
    }

    /// The most pictures and bytes kept since the last keyframe for rebuilding the verifier; past that,
    /// pictures are no longer tried early until the next keyframe.
    static let maximumHistoryPictures = 1200
    static let maximumHistoryBytes = 32 * 1024 * 1024

    private var parser = H264AnnexBParser()
    private let makeVerifier: PictureVerifierFactory
    private var sequence: Data?
    private var picture: Data?
    private var sentParameters = false
    /// The pictures handed out since the last keyframe, the keyframe first; kept while ``isTracking``.
    private var history: [Data] = []
    private var historyBytes = 0
    /// Whether ``history`` is kept: from a keyframe on, until there is too much of it or no decoder.
    private var isTracking = false
    /// The decoder pictures are tried with; it decoded the first ``decoded`` pictures of ``history``.
    private var decoder: (any PictureVerifying)?
    private var decoded = 0
    /// Whether a new decoder has to be made: after a keyframe, and after one refused a picture.
    private var needsDecoder = false
    /// How long the picture being read was when it was last tried; it is tried again only when it grew.
    private var triedLength = 0
    /// Whether a picture was handed out before the next one began.
    private var handedOutEarly = false

    /// How many pictures were handed out.
    private(set) var pictures = 0

    /// Creates an assembler.
    /// - Parameter makeVerifier: makes a decoder for a stream with these parameter sets; nil when there
    ///   is none — pictures are then handed out only when the next one begins.
    init(makeVerifier: @escaping PictureVerifierFactory) {
        self.makeVerifier = makeVerifier
    }

    /// Whether the decoder decoded everything that was handed out: only then can it try the next picture.
    private var isInStep: Bool { isTracking && decoder != nil && decoded == history.count }

    /// Whether a quiet moment is worth reporting with ``quiet()``: a picture is being read that was not
    /// tried at its present length, and there is a decoder to try it with.
    var awaitsQuiet: Bool {
        guard sequence != nil, picture != nil, let pending = parser.pendingUnit, pending.count != triedLength,
            case .slice(let isKeyframe) = H264AnnexBParser.kind(of: pending)
        else { return false }
        return isKeyframe || (sentParameters && isInStep)
    }

    /// Whether ``work(limit:)`` has something to do: a decoder to make, or pictures it has not decoded.
    var hasWork: Bool { isTracking && (needsDecoder || (decoder != nil && decoded < history.count)) }

    /// Brings the decoder in step with what was handed out: makes one when one is needed, else decodes
    /// up to `limit` pictures. Meant for the moments the recording sends nothing — handing out a picture
    /// never waits for this.
    mutating func work(limit: Int) {
        guard isTracking else { return }
        if needsDecoder {
            needsDecoder = false
            decoded = 0
            decoder = sequence.flatMap { sequence in picture.flatMap { makeVerifier(sequence, $0) } }
            if decoder == nil { stopTracking() }
            return
        }
        guard var current = decoder else { return }
        var budget = limit
        while budget > 0, decoded < history.count {
            guard current.accepts(history[decoded]) else {
                // What was handed out does not decode: no early pictures until the next keyframe.
                stopTracking()
                return
            }
            decoded += 1
            budget -= 1
        }
        decoder = current
    }

    /// Whether bytes arrived that belong to no picture after one was handed out early: the try was wrong,
    /// the stream cannot be trusted any more and the recording has to be started again.
    var isBroken: Bool { handedOutEarly && parser.discardedBytes > 0 }

    /// Takes more bytes of the recording; returns the pictures that ended with them.
    mutating func append(_ data: Data) -> [Output] {
        var outputs: [Output] = []
        for unit in parser.append(data) { take(unit, triedWith: nil, into: &outputs) }
        return outputs
    }

    /// The recording was quiet for a moment: the picture being read is tried, and handed out if whole.
    mutating func quiet() -> [Output] {
        guard awaitsQuiet, let sequence, let picture, let pending = parser.pendingUnit,
            case .slice(let isKeyframe) = H264AnnexBParser.kind(of: pending)
        else { return [] }
        triedLength = pending.count
        let tried: any PictureVerifying
        if isKeyframe {
            // A keyframe needs no picture before it: a decoder of its own tells whether it is whole.
            guard var fresh = makeVerifier(sequence, picture), fresh.accepts(pending) else { return [] }
            tried = fresh
        } else {
            guard var current = decoder, current.accepts(pending) else {
                // Still arriving. The decoder that refused it is of no use any more: a new one is made
                // and brought in step while the recording is quiet.
                decoder = nil
                decoded = 0
                needsDecoder = true
                return []
            }
            tried = current
        }
        guard let unit = parser.flushPending() else { return [] }
        handedOutEarly = true
        var outputs: [Output] = []
        take(unit, triedWith: tried, into: &outputs)
        return outputs
    }

    /// The recording ended: what was being read is the last picture.
    mutating func finish() -> [Output] {
        var outputs: [Output] = []
        for unit in parser.finish() { take(unit, triedWith: nil, into: &outputs) }
        return outputs
    }

    // MARK: Private

    /// - Parameter tried: the decoder that decoded the unit already, when it was tried and found whole.
    private mutating func take(_ unit: Data, triedWith tried: (any PictureVerifying)?, into outputs: inout [Output]) {
        switch H264AnnexBParser.kind(of: unit) {
        case .sequenceParameters:
            if unit != sequence { sentParameters = false }
            sequence = unit
        case .pictureParameters:
            if unit != picture { sentParameters = false }
            picture = unit
        case .slice(let isKeyframe):
            // Pictures before the parameters, or before the first keyframe, cannot be shown.
            guard sentParameters || isKeyframe, let sequence, let picture else { return }
            if !sentParameters {
                outputs.append(.parameters(sps: sequence, pps: picture))
                sentParameters = true
            }
            outputs.append(.frame(unit, isKeyframe: isKeyframe))
            pictures += 1
            triedLength = 0
            remember(unit, isKeyframe: isKeyframe, triedWith: tried)
        case .other:
            break
        }
    }

    /// Notes a picture that was handed out. Nothing is decoded here — that is ``work(limit:)``'s — unless
    /// the picture was tried, in which case the decoder that tried it has it already.
    private mutating func remember(_ unit: Data, isKeyframe: Bool, triedWith tried: (any PictureVerifying)?) {
        if isKeyframe {
            // A keyframe needs nothing before it: what was kept and decoded so far is not needed any more.
            history = []
            historyBytes = 0
            isTracking = true
            decoder = nil
            decoded = 0
            needsDecoder = tried == nil
        }
        guard isTracking else { return }
        history.append(unit)
        historyBytes += unit.count
        if let tried {
            decoder = tried
            decoded = history.count
        }
        if history.count > Self.maximumHistoryPictures || historyBytes > Self.maximumHistoryBytes {
            // Too much to decode again after a refusal: no early pictures until the next keyframe.
            stopTracking()
        }
    }

    private mutating func stopTracking() {
        isTracking = false
        history = []
        historyBytes = 0
        decoder = nil
        decoded = 0
        needsDecoder = false
    }
}

/// The real ``PictureVerifying``: the system's H.264 decoder.
struct VideoToolboxVerifier: PictureVerifying {
    private let session: VTDecompressionSession
    private let format: CMVideoFormatDescription

    /// Creates a decoder for a stream with these parameter sets; nil when they describe no stream or the
    /// machine has no video hardware for it.
    ///
    /// Only the hardware decoder will do: it refuses a picture that is cut short, while the software one
    /// took one in a measurement — and a verifier that takes half a picture is worse than none.
    init?(sps: Data, pps: Data) {
        var description: CMVideoFormatDescription?
        sps.withUnsafeBytes { (spsBytes: UnsafeRawBufferPointer) in
            pps.withUnsafeBytes { (ppsBytes: UnsafeRawBufferPointer) in
                guard let spsBase = spsBytes.bindMemory(to: UInt8.self).baseAddress,
                    let ppsBase = ppsBytes.bindMemory(to: UInt8.self).baseAddress
                else { return }
                let sets = [spsBase, ppsBase]
                let sizes = [sps.count, pps.count]
                CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    allocator: nil, parameterSetCount: 2, parameterSetPointers: sets, parameterSetSizes: sizes,
                    nalUnitHeaderLength: 4, formatDescriptionOut: &description)
            }
        }
        guard let description else { return nil }
        var created: VTDecompressionSession?
        let specification: [CFString: Any] = [
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true
        ]
        VTDecompressionSessionCreate(
            allocator: nil, formatDescription: description, decoderSpecification: specification as CFDictionary,
            imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &created)
        guard let created else { return nil }
        session = created
        format = description
    }

    func accepts(_ unit: Data) -> Bool {
        var length = UInt32(unit.count).bigEndian
        var bytes = Data(bytes: &length, count: 4)
        bytes.append(unit)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: 0, blockBufferOut: &block)
        guard let block else { return false }
        let copied = bytes.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
        }
        guard copied == noErr else { return false }
        var sample: CMSampleBuffer?
        var sizes = [bytes.count]
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &sizes,
            sampleBufferOut: &sample)
        guard let sample else { return false }
        // Without the asynchronous flag the handler runs before the call returns.
        var decoded = false
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) {
            decoded = $0 == noErr && $2 != nil
            _ = ($1, $3, $4)
        }
        return status == noErr && decoded
    }
}
