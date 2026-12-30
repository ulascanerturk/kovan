import AVFoundation
import AppKit
import CoreMedia
import CoreVideo
import IOSurface
import KovanCore

/// The real ``DeviceDisplaying``: an Android device's H.264 pictures on a video layer, decoded by the
/// system (ADR-0033), or an iOS simulator's screen surface as the content of a layer (ADR-0034), and the
/// user's clicks, drags, scrolling and typing turned into the device's input.
@MainActor
final class DeviceSurface: DeviceDisplaying {
    /// The least time between two reports of a decoder that is stuck.
    static let stallInterval: TimeInterval = 2

    private let surface = DeviceSurfaceView()
    private var format: CMVideoFormatDescription?
    private var lastStall = Date.distantPast
    /// The screen surface of a simulator, while one is shown.
    private var shared: DeviceSurfaceReference?

    var onStall: (@MainActor () -> Void)?

    var view: NSView { surface }

    var onInput: (@MainActor (DeviceInput) -> Void)? {
        get { surface.onInput }
        set { surface.onInput = newValue }
    }

    init() {
        // A simulator sends a frame notice only when its screen changes: a view that comes back into a
        // window is handed the surface again, so a still screen is not left blank.
        surface.onAppear = { [weak self] in self?.showShared() }
    }

    func show(_ event: DeviceScreenEvent) {
        switch event {
        case .size(let width, let height):
            surface.deviceSize = (width, height)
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
                guard isKeyframe else {
                    // The next keyframe of a recording can be seconds away: ask for a new recording.
                    reportStall()
                    return
                }
                renderer.flush()
            }
            renderer.enqueue(sample)
        case .surface(let reference):
            // The simulator draws into the surface itself: nothing is decoded and nothing is copied.
            shared = reference
            surface.videoSize = (reference.width, reference.height)
            surface.deviceSize = nil
            showShared()
        case .surfaceChanged:
            showShared()
        case .interrupted, .ended, .notice:
            // The last picture stays; a new recording brings its own parameters.
            break
        }
    }

    /// Hands the simulator's surface to the video layer as it is now. The layer shows the surface
    /// itself; a new sample each time is what tells it that the content changed.
    private func showShared() {
        guard let shared, let sample = Self.sample(of: shared) else { return }
        let renderer = surface.videoLayer.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
        renderer.enqueue(sample)
    }

    private func reportStall() {
        let now = Date()
        guard now.timeIntervalSince(lastStall) >= Self.stallInterval else { return }
        lastStall = now
        onStall?()
    }

    func focus() {
        surface.window?.makeFirstResponder(surface)
    }

    func close() {
        surface.onInput = nil
        shared = nil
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

    /// A simulator's screen surface as the video layer takes it: the surface wrapped, not copied, and
    /// marked to be shown at once. Nil when the reference is not a surface.
    static func sample(of reference: DeviceSurfaceReference) -> CMSampleBuffer? {
        guard let object = reference.object as? IOSurface else { return nil }
        var wrapped: Unmanaged<CVPixelBuffer>?
        CVPixelBufferCreateWithIOSurface(nil, unsafeBitCast(object, to: IOSurfaceRef.self), nil, &wrapped)
        guard let pixels = wrapped?.takeRetainedValue() else { return nil }
        var description: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: nil, imageBuffer: pixels, formatDescriptionOut: &description)
        guard let description else { return nil }
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: pixels, formatDescription: description, sampleTiming: &timing,
            sampleBufferOut: &sample)
        guard let sample else { return nil }
        markImmediate(sample, isKeyframe: true)
        return sample
    }

    /// Marks a sample to be shown as soon as it is there: the pictures carry no timestamps to wait for.
    private static func markImmediate(_ sample: CMSampleBuffer, isKeyframe: Bool) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
            CFArrayGetCount(attachments) > 0
        else { return }
        let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
        func set(_ key: CFString, _ value: CFBoolean) {
            CFDictionarySetValue(
                dictionary, Unmanaged.passUnretained(key).toOpaque(), Unmanaged.passUnretained(value).toOpaque())
        }
        set(kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue)
        set(kCMSampleAttachmentKey_NotSync, isKeyframe ? kCFBooleanFalse : kCFBooleanTrue)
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
        // No timestamps: every picture is shown as soon as it is decoded.
        markImmediate(sample, isKeyframe: isKeyframe)
        return sample
    }
}

/// The view of a device's picture: a video layer that keeps the picture's proportions, and the mouse and
/// the keyboard of the device.
@MainActor
final class DeviceSurfaceView: NSView {
    /// The least time between two swipes sent for the scroll wheel.
    static let scrollInterval: TimeInterval = 0.2
    /// How long typed characters are gathered before they are sent as one text.
    static let typingDelay: TimeInterval = 0.08

    let videoLayer = AVSampleBufferDisplayLayer()
    /// The size of the device's picture in pixels; zero before the first parameters.
    var videoSize = (width: 0, height: 0)
    /// The size of the device's screen in its own pixels, when the device said it: input is given in
    /// these, and the picture may be a scaled-down recording of them.
    var deviceSize: (width: Int, height: Int)?
    var onInput: (@MainActor (DeviceInput) -> Void)?
    /// Called when the view joined a window.
    var onAppear: (@MainActor () -> Void)?
    /// The least time between two moves of a touch that are sent: the device takes about forty a second.
    var moveInterval: TimeInterval = 0.025

    /// Whether a touch that began on the picture is down.
    private var isTouching = false
    private var lastMove = Date.distantPast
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
    }

    override func accessibilityLabel() -> String? { Strings.text("device.a11y.screen") }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAppear?() }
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

    /// The pixels input is given in: the device's own, turned the way the picture is (a device held
    /// sideways reports its upright size); the picture's when the device did not say.
    var inputSize: (width: Int, height: Int) {
        guard let deviceSize, videoSize.width > 0, videoSize.height > 0 else { return videoSize }
        let isTurned = (deviceSize.width > deviceSize.height) != (videoSize.width > videoSize.height)
        return isTurned ? (deviceSize.height, deviceSize.width) : deviceSize
    }

    /// Where the picture sits in the view now, measured in the pixels input is given in.
    private var geometry: DeviceGeometry {
        let size = inputSize
        return DeviceGeometry(
            videoWidth: size.width, videoHeight: size.height, viewWidth: bounds.width, viewHeight: bounds.height)
    }

    /// The device pixel under a point of the view; nil beside the picture or before there is one.
    func devicePoint(at point: CGPoint) -> (x: Int, y: Int)? {
        geometry.devicePoint(x: point.x, y: point.y)
    }

    // MARK: Mouse

    /// The touch follows the pointer as it happens: down when the button goes down, moves while it is
    /// dragged, up when it is released — so a drag scrolls the device while the user drags, and a long
    /// press is a long press. A press beside the picture is no touch.
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let point = devicePoint(at: convert(event.locationInWindow, from: nil)) else { return }
        isTouching = true
        lastMove = Date()
        emit(.touch(.down, x: point.x, y: point.y))
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTouching else { return }
        let now = Date()
        guard now.timeIntervalSince(lastMove) >= moveInterval,
            let point = devicePoint(at: clamped(convert(event.locationInWindow, from: nil)))
        else { return }
        lastMove = now
        emit(.touch(.move, x: point.x, y: point.y))
    }

    override func mouseUp(with event: NSEvent) {
        guard isTouching else { return }
        isTouching = false
        // A touch that left the picture ends at its edge.
        guard let point = devicePoint(at: clamped(convert(event.locationInWindow, from: nil))) else {
            emit(.touch(.cancel, x: 0, y: 0))
            return
        }
        emit(.touch(.up, x: point.x, y: point.y))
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
        let height = inputSize.height
        let pixels = Int(scrolled * CGFloat(height) / CGFloat(rect.height))
        let toY = min(max(from.y + pixels, 0), height - 1)
        scrolled = 0
        lastScroll = now
        guard toY != from.y else { return }
        emit(.swipe(fromX: from.x, fromY: from.y, toX: from.x, toY: toY, milliseconds: 100))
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
