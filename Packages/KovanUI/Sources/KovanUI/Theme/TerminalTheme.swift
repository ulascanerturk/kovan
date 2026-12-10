import KovanTerminal

/// The terminal colours of the dark theme, in the palette of the design tokens.
///
/// The design system defines no ANSI palette; the 16 colours below are Kovan's own, derived from the
/// status, purpose and diff tokens. The terminal engine draws the output, so the foreground is the
/// design's terminal ink rather than a token of the interface.
public enum TerminalTheme {
    /// Appearance of every terminal surface in the dark theme.
    public static let dark = TerminalAppearance(
        fontName: KovanFont.terminalFontName,
        fontSize: 13,
        foreground: TerminalColor(hex: 0xC9C7C1),
        background: TerminalColor(hex: KovanColor.Hex.surfaceGround),
        cursor: TerminalColor(hex: KovanColor.Hex.honey),
        selection: TerminalColor(hex: KovanColor.Hex.lineSelected),
        ansiPalette: [
            0x1C1E22, 0xF28B82, 0x7DD3A8, 0xF2B544, 0x8AB4F8, 0xC7A6F5, 0x6FD0E0, 0xC9C7C1,
            0x6E6C67, 0xF6B7B1, 0xB4EBCB, 0xF7CD78, 0xB3CCFA, 0xDCC6F9, 0xA5E3EE, 0xF3F1EC,
        ].map { TerminalColor(hex: $0) }
    )
}

/// Strings of the UI package's String Catalog, for the app target (menus, window titles).
public enum KovanStrings {
    /// The localized text for a key of the catalog.
    public static func text(_ key: String) -> String {
        Strings.text(key)
    }

    /// A localized string with arguments, for the app target.
    public static func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: Strings.text(key), locale: .current, arguments: arguments)
    }
}
