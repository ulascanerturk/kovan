import AppKit
import KovanCore
import SwiftTerm
import os

// The only file that imports SwiftTerm (ADR-0002). Nothing declared here is public.

/// The input handler as the lock keeps it.
///
/// A bare function value kept in a generic container is wrapped again on every `inout` access, and
/// `withLock` writes that wrapper back: read once per key press, the handler grew by two closures each
/// time until calling or releasing it overflowed the stack. Inside a struct it is stored as it is.
private struct InputHandler: Sendable {
    let send: @Sendable ([UInt8]) -> Void
}

/// Streams and the input handler shared between the surface (main actor), the parser's
/// observer queue and the PTY IO queue.
final class EngineChannels: Sendable {
    let signals: AsyncStream<TerminalSignal>
    private let alternateScreen = OSAllocatedUnfairLock(initialState: false)
    let sizeChanges: AsyncStream<TerminalSize>
    private let signalContinuation: AsyncStream<TerminalSignal>.Continuation
    private let sizeContinuation: AsyncStream<TerminalSize>.Continuation
    private let inputHandler = OSAllocatedUnfairLock<InputHandler?>(initialState: nil)

    init() {
        (signals, signalContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(256))
        (sizeChanges, sizeContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func emit(_ signal: TerminalSignal) {
        signalContinuation.yield(signal)
    }

    /// Emits `.alternateScreen` only when the state differs from the last one reported.
    func noteAlternateScreen(_ active: Bool) {
        let changed = alternateScreen.withLock { current in
            defer { current = active }
            return current != active
        }
        if changed { emit(.alternateScreen(active)) }
    }

    func emit(_ size: TerminalSize) {
        sizeContinuation.yield(size)
    }

    func setInputHandler(_ handler: @escaping @Sendable ([UInt8]) -> Void) {
        inputHandler.withLock { $0 = InputHandler(send: handler) }
    }

    func sendInput(_ bytes: [UInt8]) {
        let handler = inputHandler.withLock { $0 }
        handler?.send(bytes)
    }

    func finish() {
        signalContinuation.finish()
        sizeContinuation.finish()
    }
}

/// `TerminalEngine` on top of SwiftTerm's `TerminalView`, which is emulator, renderer and input handler in one.
final class SwiftTermEngine: TerminalEngine {
    /// Output batches up to this size count as interactive echo and get a frame at once (ADR-0012).
    private static let interactiveBatchLimit = 256

    private let channels = EngineChannels()
    private let feedSender: TerminalFeedSender
    @MainActor private let surface: SwiftTermSurface

    @MainActor
    init(scrollbackLines: Int, forCapture: Bool) {
        let surface = SwiftTermSurface(channels: channels, scrollbackLines: scrollbackLines, forCapture: forCapture)
        self.surface = surface
        feedSender = surface.terminalView.feedSender
    }

    deinit {
        channels.finish()
    }

    var signals: AsyncStream<TerminalSignal> { channels.signals }

    var sizeChanges: AsyncStream<TerminalSize> { channels.sizeChanges }

    func feed(_ bytes: [UInt8]) {
        feedSender.feed(byteArray: bytes[...])
        if bytes.count <= Self.interactiveBatchLimit {
            Task { @MainActor [surface] in surface.requestImmediateFrame() }
        }
    }

    func setInputHandler(_ handler: @escaping @Sendable ([UInt8]) -> Void) {
        channels.setInputHandler(handler)
    }

    @MainActor
    func encodePaste(_ text: String) -> [UInt8] {
        let bytes = Array(text.utf8)
        guard surface.terminalView.terminalInputStateSnapshot()?.bracketedPasteMode == true else {
            return bytes
        }
        return Array("\u{1b}[200~".utf8) + bytes + Array("\u{1b}[201~".utf8)
    }

    func snapshot(rows: Range<Int>) async -> GridSnapshot {
        await MainActor.run {
            let view = surface.terminalView
            let dimensions = view.terminalDimensions
            let clamped = max(rows.lowerBound, 0)..<max(min(rows.upperBound, dimensions.rows), max(rows.lowerBound, 0))
            return GridSnapshot(
                size: TerminalSize(cols: dimensions.cols, rows: dimensions.rows),
                firstRow: clamped.lowerBound,
                lines: clamped.isEmpty ? [] : view.visibleRowsText(clamped)
            )
        }
    }

    func bufferText(lastLines: Int) async -> [String] {
        guard lastLines > 0 else { return [] }
        return await MainActor.run {
            // Taken under the terminal's lock, like the visible rows.
            let data = surface.terminalView.getBufferAsData(kind: .active, encoding: .utf8)
            return BufferText.lastLines(of: data, count: lastLines)
        }
    }

    @MainActor
    func makeSurface() -> any TerminalSurface {
        surface
    }
}

/// Turns a buffer dump into the lines ``TerminalEngine/bufferText(lastLines:)`` returns.
enum BufferText {
    /// The last `count` lines of `data` (UTF-8, one buffer line per `\n`): unwritten cells and trailing
    /// spaces dropped, the empty lines after the last written one left out.
    static func lastLines(of data: Data, count: Int) -> [String] {
        guard count > 0 else { return [] }
        var lines = (String(bytes: data, encoding: .utf8) ?? "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                var text = line.replacingOccurrences(of: "\u{0}", with: " ")
                while let last = text.last, last == " " || last == "\r" { text.removeLast() }
                return text
            }
        while let last = lines.last, last.isEmpty { lines.removeLast() }
        return Array(lines.suffix(count))
    }
}

/// The SwiftTerm view, extended with the buffer switch notification (normal / alternate screen).
private final class KovanTerminalView: TerminalView {
    private nonisolated let channels: EngineChannels

    init(frame: NSRect, channels: EngineChannels) {
        self.channels = channels
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("KovanTerminalView is created in code only")
    }

    /// Called on the parser's queue when the active buffer may have changed.
    nonisolated override func bufferActivated(source: Terminal) {
        super.bufferActivated(source: source)
        channels.noteAlternateScreen(source.isCurrentBufferAlternate)
    }

    /// Set while ``hitTest(_:)`` asks the window what is on top, so that the nested hit test answers plainly.
    private var isTestingOcclusion = false

    /// A point that another view of the window covers (the palette, an overlay screen, a banner) is not
    /// the terminal's.
    ///
    /// SwiftTerm shows its pointer (the I-beam) on every mouse move inside its bounds, unless its own
    /// `hitTest` says a subview has the point — that is how its find bar keeps the arrow. Views stacked
    /// over the terminal by the UI are siblings, not subviews, so without this the I-beam would appear
    /// over their buttons as well.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        guard !isTestingOcclusion, let window, let superview, let contentView = window.contentView else {
            return hit
        }
        isTestingOcclusion = true
        defer { isTestingOcclusion = false }
        let locationInWindow = superview.convert(point, to: nil)
        let top = contentView.hitTest(contentView.superview?.convert(locationInWindow, from: nil) ?? locationInWindow)
        guard let top, top !== self, !top.isDescendant(of: self) else { return hit }
        return nil
    }
}

/// The terminal for assistive programs (design §15.18). SwiftTerm posts "value changed" and "selected text
/// changed" on macOS but tells neither what the view is nor what it shows, so VoiceOver found nothing here.
/// The text is read when it is asked for and never kept; the UI gives the view its label.
extension KovanTerminalView {
    private var accessibilityText: TerminalAccessibilityText {
        let rows = terminalDimensions.rows
        return TerminalAccessibilityText(lines: rows > 0 ? visibleRowsText(0..<rows) : [], keeping: caretRow + 1)
    }

    /// The height of one row; the view's own height when it has no rows yet.
    private var rowHeight: CGFloat { bounds.height / CGFloat(max(terminalDimensions.rows, 1)) }

    /// The visible row of the cursor, counted from the top.
    private var caretRow: Int {
        let fromTop = isFlipped ? caretFrame.midY : bounds.height - caretFrame.midY
        return min(max(Int(fromTop / max(rowHeight, 1)), 0), max(terminalDimensions.rows - 1, 0))
    }

    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }

    override func accessibilityValue() -> Any? { accessibilityText.text }

    override func accessibilityNumberOfCharacters() -> Int { accessibilityText.count }

    override func accessibilityVisibleCharacterRange() -> NSRange {
        NSRange(location: 0, length: accessibilityText.count)
    }

    override func accessibilitySelectedText() -> String? { getSelection() ?? "" }

    override func accessibilityInsertionPointLineNumber() -> Int { caretRow }

    override func accessibilityLine(for index: Int) -> Int { accessibilityText.row(at: index) }

    override func accessibilityRange(forLine line: Int) -> NSRange { accessibilityText.range(ofRow: line) }

    override func accessibilityString(for range: NSRange) -> String? { accessibilityText.string(in: range) }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        accessibilityText.string(in: range).map { NSAttributedString(string: $0) }
    }

    /// The rows a range touches, over their whole width, in screen coordinates.
    override func accessibilityFrame(for range: NSRange) -> NSRect {
        guard let window else { return .zero }
        let text = accessibilityText
        let first = text.row(at: range.location)
        let last = max(text.row(at: range.location + max(range.length - 1, 0)), first)
        let top = CGFloat(first) * rowHeight
        let height = CGFloat(last - first + 1) * rowHeight
        let rect = NSRect(
            x: 0, y: isFlipped ? top : bounds.height - top - height, width: bounds.width, height: height)
        return window.convertToScreen(convert(rect, to: nil))
    }
}

/// The SwiftTerm view and its delegate.
@MainActor
private final class SwiftTermSurface: NSObject, TerminalSurface, TerminalViewDelegate {
    let terminalView: KovanTerminalView
    private let channels: EngineChannels
    private var shellIntegrationObservation: TerminalOscObservation?

    var view: NSView { terminalView }

    /// SwiftTerm draws only while its view is in a visible window, so a surface that the UI has taken
    /// out of the view hierarchy already draws nothing. The flag additionally stops immediate frames.
    /// (Hiding the view instead is not an option: SwiftTerm does not resume drawing after an unhide
    /// that happens before the view joins a window.)
    var isRenderingPaused = false
    private var applied: TerminalAppearance?

    init(channels: EngineChannels, scrollbackLines: Int, forCapture: Bool) {
        self.channels = channels
        terminalView = KovanTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), channels: channels)
        super.init()
        terminalView.terminalDelegate = self
        terminalView.changeScrollback(scrollbackLines)
        // Option composes what the keyboard layout puts behind a key (⌥4 is "$" on a Turkish layout);
        // on keys that carry no text it stays Meta, so ⌥← / ⌥⌫ / ⌥⏎ keep their shell and agent meaning.
        terminalView.optionAsMetaKey = false
        terminalView.optionAsMetaKeyForFunctionalKeys = true
        // A scroll bar that is always there and can be dragged; the overlay style cannot be grabbed.
        terminalView.scrollerStyle = .legacy
        if forCapture {
            terminalView.suspendsRenderingWhenNotVisible = false
        } else {
            // Metal needs a GPU device; a machine without one keeps the CoreGraphics renderer.
            try? terminalView.setUseMetal(true)
        }
        shellIntegrationObservation = terminalView.observeOscEvents(codes: [133]) { [channels] event in
            if let signal = SignalParsing.shellIntegration(payload: event.payload) {
                channels.emit(signal)
            }
        }
    }

    func apply(_ appearance: TerminalAppearance) {
        // A theme change keeps the font; setting it again would measure the grid of a running session anew.
        if applied?.fontName != appearance.fontName || applied?.fontSize != appearance.fontSize {
            let size = CGFloat(appearance.fontSize)
            terminalView.font =
                NSFont(name: appearance.fontName, size: size)
                ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
        applied = appearance
        terminalView.nativeForegroundColor = NSColor(appearance.foreground)
        terminalView.nativeBackgroundColor = NSColor(appearance.background)
        terminalView.caretColor = NSColor(appearance.cursor)
        terminalView.selectedTextBackgroundColor = NSColor(appearance.selection)
        if appearance.ansiPalette.count == 16 {
            terminalView.installColors(appearance.ansiPalette.map(SwiftTerm.Color.init))
        }
        // After the colours: a program that subscribed to the notification asks for them right away.
        terminalView.updateColorScheme(appearance.isDark ? .dark : .light)
    }

    func requestImmediateFrame() {
        guard !isRenderingPaused, terminalView.window != nil else { return }
        // Mark the frame dirty as well: output parsed while the view was outside a window is not
        // drawn by itself once the view joins one.
        terminalView.requestRedraw()
        terminalView.drawMetalFrameNow()
    }

    func focus() {
        terminalView.window?.makeFirstResponder(terminalView)
    }

    func performFind(_ action: TerminalFindAction) {
        // The view first: closing the find bar hands the keyboard back to it, and ⌘G without a bar
        // moves its selection.
        focus()
        // SwiftTerm reads the command from the tag of the menu item that sends the standard action.
        let item = NSMenuItem()
        item.tag = Int(action.panelAction.rawValue)
        terminalView.performFindPanelAction(item)
    }

    // MARK: TerminalViewDelegate

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        let scale = source.window?.backingScaleFactor ?? 1
        channels.emit(
            TerminalSize(
                cols: newCols,
                rows: newRows,
                pixelWidth: Int(source.bounds.width * scale),
                pixelHeight: Int(source.bounds.height * scale)
            )
        )
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        channels.emit(.title(SignalParsing.bounded(title)))
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory, let signal = SignalParsing.workingDirectory(directory) else { return }
        channels.emit(signal)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        channels.sendInput(Array(data))
    }

    func scrolled(source: TerminalView, position: Double) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func bell(source: TerminalView) {
        channels.emit(.bell)
    }

    func notification(source: TerminalView, title: String, body: String) {
        channels.emit(
            .notification(
                title: title.isEmpty ? nil : SignalParsing.bounded(title),
                body: SignalParsing.bounded(body)
            )
        )
    }

    func progressReport(source: TerminalView, report: Terminal.ProgressReport) {
        channels.emit(.progress(state: ProgressState(report.state), percent: report.progress.map(Int.init)))
    }

    /// OSC 52. The host decides whether the clipboard may be written; nothing is copied here.
    func clipboardCopy(source: TerminalView, content: Data) {
        guard let text = String(data: content, encoding: .utf8) else { return }
        channels.emit(.clipboardWrite(SignalParsing.bounded(text)))
    }

    /// A link was activated. The host applies the scheme allow-list; nothing is opened here.
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard link.count <= SignalParsing.maximumTextLength, let url = URL(string: link) else { return }
        channels.emit(.hyperlink(url))
    }
}

extension NSColor {
    fileprivate convenience init(_ color: TerminalColor) {
        self.init(
            srgbRed: CGFloat(color.red) / 255,
            green: CGFloat(color.green) / 255,
            blue: CGFloat(color.blue) / 255,
            alpha: 1
        )
    }
}

extension SwiftTerm.Color {
    fileprivate convenience init(_ color: TerminalColor) {
        // SwiftTerm colours have 16 bits per channel.
        self.init(red: UInt16(color.red) * 257, green: UInt16(color.green) * 257, blue: UInt16(color.blue) * 257)
    }
}

extension ProgressState {
    fileprivate init(_ state: Terminal.ProgressReportState) {
        switch state {
        case .remove: self = .removed
        case .set: self = .normal
        case .error: self = .error
        case .indeterminate: self = .indeterminate
        case .pause: self = .paused
        }
    }
}

extension TerminalFindAction {
    /// The standard find panel action the command stands for; its raw value is the tag AppKit's find
    /// menu items carry.
    var panelAction: NSFindPanelAction {
        switch self {
        case .show: .showFindPanel
        case .next: .next
        case .previous: .previous
        case .useSelection: .setFindString
        }
    }
}

extension TerminalEngines {
    /// Sets the receiver of finished frames, for measurements only (ADR-0037): called for every frame of any
    /// terminal in this process once the GPU has completed it, on a Metal thread, or after a software draw.
    /// It runs on the render path, so it has to be short. Nil, the normal state, stops the calls.
    public static func observeFrames(_ handler: (@Sendable () -> Void)?) {
        TerminalView.onFramePresented = handler
    }
}
