import Foundation

/// The editor's colours, taken from Kovan's design tokens over VS Code's dark theme (ADR-0021). Syntax
/// colours stay VS Code's; the surfaces, lines, selection and cursor are Kovan's.
enum EditorTheme {
    typealias Hex = KovanColor.Hex

    /// Monaco theme colours by name, as `#RRGGBB` or `#RRGGBBAA`.
    static let colors: [String: String] = [
        "editor.background": css(Hex.surfaceGround),
        "editor.foreground": css(Hex.ink),
        "editorGutter.background": css(Hex.surfaceGround),
        "editorLineNumber.foreground": css(Hex.termGutter),
        "editorLineNumber.activeForeground": css(Hex.inkSecondary),
        "editor.lineHighlightBackground": css(Hex.surfaceHover),
        "editor.lineHighlightBorder": css(Hex.surfaceHover),
        "editor.selectionBackground": css(Hex.honey, alpha: 0x40),
        "editor.inactiveSelectionBackground": css(Hex.honey, alpha: 0x22),
        "editor.selectionHighlightBackground": css(Hex.honey, alpha: 0x1C),
        "editor.wordHighlightBackground": css(Hex.surfaceSelected),
        "editor.findMatchBackground": css(Hex.honey, alpha: 0x66),
        "editor.findMatchHighlightBackground": css(Hex.honey, alpha: 0x2A),
        "editorCursor.foreground": css(Hex.honey),
        "editorIndentGuide.background1": css(Hex.lineSubtle),
        "editorIndentGuide.activeBackground1": css(Hex.lineStrong),
        "editorWhitespace.foreground": css(Hex.lineStrong),
        "editorWidget.background": css(Hex.surfaceOverlay),
        "editorWidget.border": css(Hex.line),
        "editorSuggestWidget.background": css(Hex.surfaceOverlay),
        "editorSuggestWidget.border": css(Hex.line),
        "editorSuggestWidget.selectedBackground": css(Hex.surfaceSelected),
        "editorHoverWidget.background": css(Hex.surfaceOverlay),
        "editorHoverWidget.border": css(Hex.line),
        "editorStickyScroll.background": css(Hex.surfaceGround),
        "editorStickyScrollHover.background": css(Hex.surfaceHover),
        "input.background": css(Hex.surfaceTile),
        "input.border": css(Hex.line),
        "focusBorder": css(Hex.honeyLine),
        "list.hoverBackground": css(Hex.surfaceHover),
        "list.activeSelectionBackground": css(Hex.surfaceSelected),
        "minimap.background": css(Hex.surfaceGround),
        "minimapSlider.background": css(Hex.lineStrong, alpha: 0x66),
        "scrollbarSlider.background": css(Hex.lineStrong, alpha: 0x99),
        "scrollbarSlider.hoverBackground": css(Hex.lineSelected, alpha: 0x99),
        "scrollbarSlider.activeBackground": css(Hex.lineControl, alpha: 0x99),
        "scrollbar.shadow": "#00000000",
        "widget.shadow": "#00000066",
    ]

    /// `#RRGGBB`, or `#RRGGBBAA` with an alpha byte.
    static func css(_ hex: UInt32, alpha: UInt8? = nil) -> String {
        let rgb = String(format: "#%06X", hex & 0xFF_FFFF)
        return alpha.map { rgb + String(format: "%02X", $0) } ?? rgb
    }
}
