import AppKit
import KovanCore

/// A terminal emulator behind an engine-neutral contract (ADR-0002, ADR-0012).
///
/// The engine parses PTY output, owns the drawing surface and turns keyboard, paste and mouse
/// input into bytes for the PTY. Nothing outside the engine adapter knows the concrete engine.
public protocol TerminalEngine: AnyObject, Sendable {
    /// Hands PTY output to the emulator. Callable from any thread; parsing does not block the caller's queue
    /// for longer than the engine's own back-pressure.
    func feed(_ bytes: [UInt8])

    /// Sets the receiver of the bytes the terminal wants written to the PTY: encoded keys, paste,
    /// mouse reports and replies to terminal queries. The handler may be called on any thread.
    func setInputHandler(_ handler: @escaping @Sendable ([UInt8]) -> Void)

    /// Out-of-band signals extracted from program output. Single consumer.
    var signals: AsyncStream<TerminalSignal> { get }

    /// Grid size changes that follow a resize of the surface; the host forwards them to the PTY. Single consumer.
    var sizeChanges: AsyncStream<TerminalSize> { get }

    /// Encodes text for the PTY the way a paste would arrive: wrapped in bracketed-paste markers
    /// when the running program enabled that mode.
    @MainActor func encodePaste(_ text: String) -> [UInt8]

    /// Copies the text of the given visible rows, for search and classification.
    func snapshot(rows: Range<Int>) async -> GridSnapshot

    /// The last lines of the active buffer, scrollback included, oldest first: one string per buffer
    /// line, without trailing padding, and without the empty lines below the last written one. For the
    /// side assistant's context (ADR-0015). Zero or fewer lines asked for return none.
    func bufferText(lastLines: Int) async -> [String]

    /// The drawing surface of this engine. Every call returns the same surface.
    @MainActor func makeSurface() -> any TerminalSurface
}

/// The view an engine draws into, opaque to the UI layer.
@MainActor
public protocol TerminalSurface: AnyObject {
    /// The view to embed. The UI must not inspect its type.
    var view: NSView { get }

    /// Set for sessions that are not visible: emulation continues, immediate frames stop. The UI also takes
    /// the surface's view out of the window, which is what stops regular drawing.
    var isRenderingPaused: Bool { get set }

    /// Applies fonts and colours.
    func apply(_ appearance: TerminalAppearance)

    /// Draws a frame now instead of at the next display refresh. Used for interactive echo.
    func requestImmediateFrame()

    /// Makes the surface the first responder of its window.
    func focus()

    /// Runs a find command on the surface's own search: the surface takes the keyboard and shows its
    /// find bar, or moves to a match. Called for the terminal in front when the keyboard is elsewhere
    /// in the window (design §15.8); with the keyboard on the surface the engine answers the standard
    /// find actions itself.
    func performFind(_ action: TerminalFindAction)
}

/// The find commands a surface answers (⌘F, ⌘G, ⇧⌘G, ⌘E).
public enum TerminalFindAction: Sendable, Equatable, CaseIterable {
    /// Show the find bar, prefilled with the selection or the last search.
    case show
    /// Go to the next match.
    case next
    /// Go to the previous match.
    case previous
    /// Make the selection the search text and show the find bar.
    case useSelection
}

/// Text of a range of visible rows.
public struct GridSnapshot: Sendable, Equatable {
    /// The grid size when the snapshot was taken.
    public var size: TerminalSize
    /// Index of the first row in `lines`, counted from the top of the visible grid.
    public var firstRow: Int
    /// One string per row, without trailing padding.
    public var lines: [String]

    /// Creates a snapshot.
    public init(size: TerminalSize, firstRow: Int, lines: [String]) {
        self.size = size
        self.firstRow = firstRow
        self.lines = lines
    }
}

/// An sRGB colour with 8 bits per channel.
public struct TerminalColor: Hashable, Sendable {
    /// Red component.
    public var red: UInt8
    /// Green component.
    public var green: UInt8
    /// Blue component.
    public var blue: UInt8

    /// Creates a colour from its components.
    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Creates a colour from a `0xRRGGBB` value.
    public init(hex: UInt32) {
        self.init(
            red: UInt8((hex >> 16) & 0xFF),
            green: UInt8((hex >> 8) & 0xFF),
            blue: UInt8(hex & 0xFF)
        )
    }
}

/// Fonts and colours of a terminal surface.
public struct TerminalAppearance: Equatable, Sendable {
    /// PostScript or family name of the font; the system monospaced font is used when it cannot be loaded.
    public var fontName: String
    /// Font size in points.
    public var fontSize: Double
    /// Default text colour.
    public var foreground: TerminalColor
    /// Background colour.
    public var background: TerminalColor
    /// Cursor colour.
    public var cursor: TerminalColor
    /// Selection background colour.
    public var selection: TerminalColor
    /// The 16 ANSI colours: 8 normal followed by 8 bright. Ignored unless it has exactly 16 entries.
    public var ansiPalette: [TerminalColor]
    /// Whether the colours are a dark theme; programs that ask the terminal for its colour scheme get this answer.
    public var isDark: Bool

    /// Creates an appearance.
    public init(
        fontName: String,
        fontSize: Double,
        foreground: TerminalColor,
        background: TerminalColor,
        cursor: TerminalColor,
        selection: TerminalColor,
        ansiPalette: [TerminalColor] = [],
        isDark: Bool = true
    ) {
        self.fontName = fontName
        self.fontSize = fontSize
        self.foreground = foreground
        self.background = background
        self.cursor = cursor
        self.selection = selection
        self.ansiPalette = ansiPalette
        self.isDark = isDark
    }
}

/// Creates terminal engines without exposing the concrete engine type.
public enum TerminalEngines {
    /// Creates the default engine of this build (SwiftTerm, ADR-0002).
    /// - Parameters:
    ///   - scrollbackLines: number of scrollback rows the engine retains.
    ///   - forCapture: configure the engine for rendering a window into an image (snapshot tests,
    ///     previews): software drawing, because a GPU layer cannot be captured from a view, and no
    ///     pause while the window is not visible, because a capture may run on a locked screen.
    @MainActor
    public static func makeDefault(scrollbackLines: Int = 10_000, forCapture: Bool = false) -> any TerminalEngine {
        SwiftTermEngine(scrollbackLines: scrollbackLines, forCapture: forCapture)
    }
}
