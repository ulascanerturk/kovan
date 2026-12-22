import Foundation

/// The editor's colours, taken from Kovan's design tokens over VS Code's dark or light theme
/// (ADR-0021). Syntax colours stay VS Code's; the surfaces, lines, selection and cursor are Kovan's.
enum EditorTheme {
    /// What the page needs to draw a theme; the arguments of `kovan.configure`.
    static func arguments(isDark: Bool) -> [String: Any] {
        ["theme": colors(isDark: isDark), "tokens": pageTokens(isDark: isDark), "isDark": isDark]
    }

    /// The design tokens the page's own style sheets use (`var(--ink)` and the like), by CSS name.
    static func pageTokens(isDark: Bool) -> [String: String] {
        let hex = KovanPalette.of(isDark: isDark)
        return [
            "surface-ground": hex.surfaceGround, "surface-chrome": hex.surfaceChrome,
            "surface-raised": hex.surfaceRaised, "surface-tile": hex.surfaceTile, "line": hex.line,
            "line-strong": hex.lineStrong, "ink-strong": hex.inkStrong, "ink": hex.ink,
            "ink-secondary": hex.inkSecondary, "ink-muted": hex.inkMuted, "honey-ink": hex.honeyInk,
            "honey-line": hex.honeyLine,
        ].mapValues { css($0) }
    }

    /// Monaco theme colours by name, as `#RRGGBB` or `#RRGGBBAA`.
    static func colors(isDark: Bool) -> [String: String] {
        let hex = KovanPalette.of(isDark: isDark)
        return [
            "editor.background": css(hex.surfaceGround),
            "editor.foreground": css(hex.ink),
            "editorGutter.background": css(hex.surfaceGround),
            "editorLineNumber.foreground": css(isDark ? hex.termGutter : hex.inkMuted),
            "editorLineNumber.activeForeground": css(hex.inkSecondary),
            "editor.lineHighlightBackground": css(hex.surfaceHover),
            "editor.lineHighlightBorder": css(hex.surfaceHover),
            "editor.selectionBackground": css(hex.honey, alpha: 0x40),
            "editor.inactiveSelectionBackground": css(hex.honey, alpha: 0x22),
            "editor.selectionHighlightBackground": css(hex.honey, alpha: 0x1C),
            "editor.wordHighlightBackground": css(hex.surfaceSelected),
            "editor.findMatchBackground": css(hex.honey, alpha: 0x66),
            "editor.findMatchHighlightBackground": css(hex.honey, alpha: 0x2A),
            "editorCursor.foreground": css(hex.honeyInk),
            "editorIndentGuide.background1": css(hex.lineSubtle),
            "editorIndentGuide.activeBackground1": css(hex.lineStrong),
            "editorWhitespace.foreground": css(hex.lineStrong),
            "editorWidget.background": css(hex.surfaceOverlay),
            "editorWidget.border": css(hex.line),
            "editorSuggestWidget.background": css(hex.surfaceOverlay),
            "editorSuggestWidget.border": css(hex.line),
            "editorSuggestWidget.selectedBackground": css(hex.surfaceSelected),
            "editorHoverWidget.background": css(hex.surfaceOverlay),
            "editorHoverWidget.border": css(hex.line),
            "editorStickyScroll.background": css(hex.surfaceGround),
            "editorStickyScrollHover.background": css(hex.surfaceHover),
            "input.background": css(hex.surfaceTile),
            "input.border": css(hex.line),
            "focusBorder": css(hex.honeyLine),
            "list.hoverBackground": css(hex.surfaceHover),
            "list.activeSelectionBackground": css(hex.surfaceSelected),
            "minimap.background": css(hex.surfaceGround),
            "minimapSlider.background": css(hex.lineStrong, alpha: 0x66),
            "scrollbarSlider.background": css(hex.lineStrong, alpha: 0x99),
            "scrollbarSlider.hoverBackground": css(hex.lineSelected, alpha: 0x99),
            "scrollbarSlider.activeBackground": css(hex.lineControl, alpha: 0x99),
            "scrollbar.shadow": "#00000000",
            "widget.shadow": isDark ? "#00000066" : "#1A181426",
        ]
    }

    /// `#RRGGBB`, or `#RRGGBBAA` with an alpha byte.
    static func css(_ hex: UInt32, alpha: UInt8? = nil) -> String {
        let rgb = String(format: "#%06X", hex & 0xFF_FFFF)
        return alpha.map { rgb + String(format: "%02X", $0) } ?? rgb
    }
}
