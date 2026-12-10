/// The size of a terminal grid, in cells and in pixels.
///
/// The pixel dimensions are passed to the PTY (`winsize`) for programs that draw images;
/// they are zero when unknown.
public struct TerminalSize: Hashable, Codable, Sendable {
    /// Number of columns.
    public var cols: Int
    /// Number of rows.
    public var rows: Int
    /// Width of the grid in pixels, or zero when unknown.
    public var pixelWidth: Int
    /// Height of the grid in pixels, or zero when unknown.
    public var pixelHeight: Int

    /// Creates a terminal size.
    public init(cols: Int, rows: Int, pixelWidth: Int = 0, pixelHeight: Int = 0) {
        self.cols = cols
        self.rows = rows
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    /// The conventional default grid, used before a view has been laid out.
    public static let standard = TerminalSize(cols: 80, rows: 24)
}
