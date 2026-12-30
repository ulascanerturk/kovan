import KovanTerminal

/// The terminal colours of both themes, in the palette of the design tokens.
///
/// The design system defines no ANSI palette; the 16 colours of each theme are Kovan's own, derived from the
/// status, purpose and diff tokens. In the light theme "white" is a dark grey, so that text printed in any
/// of the 16 colours stays readable on the light ground. The terminal engine draws the output, so the foreground is the
/// design's terminal ink rather than a token of the interface.
public enum TerminalTheme {
    /// Appearance of every terminal surface in the dark theme.
    public static let dark = TerminalAppearance(
        fontName: KovanFont.terminalFontName,
        fontSize: 13,
        foreground: TerminalColor(hex: 0xC9C7C1),
        background: TerminalColor(hex: KovanPalette.dark.surfaceGround),
        cursor: TerminalColor(hex: KovanPalette.dark.honey),
        selection: TerminalColor(hex: KovanPalette.dark.lineSelected),
        ansiPalette: [
            0x1C1E22, 0xF28B82, 0x7DD3A8, 0xF2B544, 0x8AB4F8, 0xC7A6F5, 0x6FD0E0, 0xC9C7C1,
            0x6E6C67, 0xF6B7B1, 0xB4EBCB, 0xF7CD78, 0xB3CCFA, 0xDCC6F9, 0xA5E3EE, 0xF3F1EC,
        ].map { TerminalColor(hex: $0) },
        isDark: true
    )

    /// Appearance of every terminal surface in the light theme.
    public static let light = TerminalAppearance(
        fontName: KovanFont.terminalFontName,
        fontSize: 13,
        foreground: TerminalColor(hex: KovanPalette.light.ink),
        background: TerminalColor(hex: KovanPalette.light.surfaceGround),
        cursor: TerminalColor(hex: KovanPalette.light.honeyInk),
        selection: TerminalColor(hex: KovanPalette.light.lineStrong),
        ansiPalette: [
            0x1A1814, 0xB3261E, 0x1B6E46, 0x8A5A00, 0x2F5FB8, 0x7A4BC4, 0x137487, 0x5F5A50,
            0x6F695D, 0x8F1F18, 0x1B5E3D, 0x6E4800, 0x244C96, 0x6239A3, 0x0E5C6B, 0x4F4B43,
        ].map { TerminalColor(hex: $0) },
        isDark: false
    )

    /// The appearance of a theme.
    public static func of(isDark: Bool) -> TerminalAppearance { isDark ? dark : light }
}

/// Strings of the UI package's String Catalog, for the app target (menus, window titles).
public enum KovanStrings {
    /// Changes the language of every text of the app; the views redraw themselves.
    public static func use(_ language: AppLanguage) {
        Localizer.shared.use(language)
    }

    /// The localized text for a key of the catalog.
    public static func text(_ key: String) -> String {
        Strings.text(key)
    }

    /// A localized string with arguments, for the app target.
    public static func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: Strings.text(key), locale: .current, arguments: arguments)
    }
}
