import AVFoundation
import AppKit
import CoreMedia
import KovanCore

/// The real ``DeviceDisplaying`` (ADR-0033): the device's H.264 pictures on a video layer, decoded by
/// the system, and the user's clicks, drags, scrolling and typing turned into the device's input.
@MainActor
final class DeviceSurface: DeviceDisplaying {
    private let surface = DeviceSurfaceView()
    private var format: CMVideoFormatDescription?

    var view: NSView { surface }

    var onInput: (@MainActor (DeviceInput) -> Void)? {
        get { surface.onInput }
        set { surface.onInput = newValue }
    }

    func show(_ event: DeviceScreenEvent) {
        switch event {
        case .parameters(let sps, let pps):
            format = Self.format(sps: sps, pps: pps)
            if let format {
                let size = CMVideoFormatDescriptionGetDimensions(format)
                surface.videoSize = (Int(size.width), Int(size.height))
            }
        case .frame(let unit, let isKeyframe):
            guard let format, let sample = Self.sample(unit, isKeyframe: isKeyframe, format: format) else { return }
            let renderer = surface.videoLayer.sampleBufferRenderer
            // A decoder that failed (a picture was lost) starts again from the next keyframe.
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
                guard isKeyframe else { return }
                renderer.flush()
            }
            renderer.enqueue(sample)
        case .interrupted, .ended:
            // The last picture stays; a new recording brings its own parameters.
            break
        }
    }

    func focus() {
        surface.window?.makeFirstResponder(surface)
    }

    func close() {
        surface.onInput = nil
        surface.videoLayer.sampleBufferRenderer.flush(removingDisplayedImage: true)
        surface.removeFromSuperview()
    }

    // MARK: Samples

    /// The description of the stream from its parameter sets.
    static func format(sps: Data, pps: Data) -> CMVideoFormatDescription? {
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
        return description
    }

    /// One picture as the video layer takes it: the unit behind its length, marked to be shown at once.
    static func sample(_ unit: Data, isKeyframe: Bool, format: CMVideoFormatDescription) -> CMSampleBuffer? {
        var length = UInt32(unit.count).bigEndian
        var bytes = Data(bytes: &length, count: 4)
        bytes.append(unit)
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes.count, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes.count, flags: 0, blockBufferOut: &block)
        guard let block else { return nil }
        let copied = bytes.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
        }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        var sizes = [bytes.count]
        CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
            sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &sizes,
            sampleBufferOut: &sample)
        guard let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
            CFArrayGetCount(attachments) > 0
        {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            func set(_ key: CFString, _ value: CFBoolean) {
                CFDictionarySetValue(
                    dictionary, Unmanaged.passUnretained(key).toOpaque(), Unmanaged.passUnretained(value).toOpaque())
            }
            // No timestamps: every picture is shown as soon as it is decoded.
            set(kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue)
            set(kCMSampleAttachmentKey_NotSync, isKeyframe ? kCFBooleanFalse : kCFBooleanTrue)
        }
        return sample
    }
}

/// The view of a device's picture: a video layer that keeps the picture's proportions, and the mouse and
/// the keyboard of the device.
@MainActor
final class DeviceSurfaceView: NSView {
    /// How far the pointer may move, in points, for a click to stay a tap.
    static let tapSlop: CGFloat = 8
    /// The least time between two swipes sent for the scroll wheel.
    static let scrollInterval: TimeInterval = 0.2
    /// How long typed characters are gathered before they are sent as one text.
    static let typingDelay: TimeInterval = 0.08

    let videoLayer = AVSampleBufferDisplayLayer()
    /// The size of the device's picture in pixels; zero before the first parameters.
    var videoSize = (width: 0, height: 0)
    var onInput: (@MainActor (DeviceInput) -> Void)?

    private var pressed: (point: CGPoint, at: Date)?
    private var scrolled: CGFloat = 0
    private var lastScroll = Date.distantPast
    private var typed = ""
    private var typing: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        videoLayer.videoGravity = .resizeAspect
        layer?.addSublayer(videoLayer)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(Strings.text("device.a11y.screen"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // Points are measured from the top left, like the device's pixels.
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer.frame = bounds
        CATransaction.commit()
    }

    /// Where the picture sits in the view now.
    private var geometry: DeviceGeometry {
        DeviceGeometry(
            videoWidth: videoSize.width, videoHeight: videoSize.height, viewWidth: bounds.width,
            viewHeight: bounds.height)
    }

    /// The device pixel under a point of the view; nil beside the picture or before there is one.
    func devicePoint(at point: CGPoint) -> (x: Int, y: Int)? {
        geometry.devicePoint(x: point.x, y: point.y)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressed = (convert(event.locationInWindow, from: nil), Date())
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return }
        self.pressed = nil
        let released = convert(event.locationInWindow, from: nil)
        guard let from = devicePoint(at: pressed.point) else { return }
        let moved = hypot(released.x - pressed.point.x, released.y - pressed.point.y)
        guard moved >= Self.tapSlop, let to = devicePoint(at: clamped(released)) else {
            emit(.tap(x: from.x, y: from.y))
            return
        }
        let milliseconds = Int(Date().timeIntervalSince(pressed.at) * 1000)
        emit(.swipe(fromX: from.x, fromY: from.y, toX: to.x, toY: to.y, milliseconds: milliseconds))
    }

    /// The scroll wheel drags the picture: what was scrolled since the last swipe is sent as one, at
    /// most five a second.
    override func scrollWheel(with event: NSEvent) {
        scrolled += event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 12)
        let now = Date()
        guard abs(scrolled) >= 12, now.timeIntervalSince(lastScroll) >= Self.scrollInterval else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard let from = devicePoint(at: point), let rect = geometry.fittedRect else {
            scrolled = 0
            return
        }
        let pixels = Int(scrolled * CGFloat(videoSize.height) / CGFloat(rect.height))
        let toY = min(max(from.y + pixels, 0), videoSize.height - 1)
        scrolled = 0
        lastScroll = now
        guard toY != from.y else { return }
        emit(.swipe(fromX: from.x, fromY: from.y, toX: from.x, toY: toY, milliseconds: 150))
    }

    /// A point brought back into the picture: a drag that ends beside it ends at its edge.
    private func clamped(_ point: CGPoint) -> CGPoint {
        guard let rect = geometry.fittedRect else { return point }
        return CGPoint(
            x: min(max(point.x, rect.x), rect.x + rect.width), y: min(max(point.y, rect.y), rect.y + rect.height))
    }

    // MARK: Keyboard

    /// The keys that are not text, by their virtual key code.
    static func key(forKeyCode code: UInt16) -> DeviceKey? {
        switch code {
        case 36, 76: .enter
        case 51: .delete
        case 48: .tab
        case 53: .back
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        default: nil
        }
    }

    override func keyDown(with event: NSEvent) {
        // Shortcuts of the app (⌘K, ⌘W, …) are not the device's.
        guard event.modifierFlags.isDisjoint(with: [.command, .control]) else {
            super.keyDown(with: event)
            return
        }
        if let key = Self.key(forKeyCode: event.keyCode) {
            emit(.key(key))
            return
        }
        guard let characters = event.characters, !characters.isEmpty else { return }
        typed += characters
        typing?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flushTyped() }
        typing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.typingDelay, execute: work)
    }

    /// Sends the characters gathered so far as one text.
    func flushTyped() {
        typing?.cancel()
        typing = nil
        guard !typed.isEmpty else { return }
        let text = typed
        typed = ""
        onInput?(.text(text))
    }

    /// Sends an input; text that was typed before it goes first.
    private func emit(_ input: DeviceInput) {
        flushTyped()
        onInput?(input)
    }
}
