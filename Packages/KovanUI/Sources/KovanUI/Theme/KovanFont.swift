import AppKit
import CoreText
import SwiftUI

/// The two type families of the design: Inter for the interface, JetBrains Mono for the terminal
/// and for monospaced details. Both are bundled (SIL Open Font License) and registered per process.
public enum KovanFont {
    /// PostScript family name of the interface font.
    public static let interfaceFamily = "Inter"
    /// PostScript family name of the monospaced font.
    public static let monoFamily = "JetBrains Mono"

    /// Registers the bundled fonts for this process. Safe to call more than once.
    @MainActor
    public static func registerBundledFonts() {
        guard !didRegister else { return }
        didRegister = true
        let urls = Bundle.module.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls {
            // A font that is already registered (for example installed system-wide) is not an error.
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    @MainActor private static var didRegister = false

    /// The interface font. Falls back to the system font when Inter is not registered.
    public static func interface(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(interfaceFamily, fixedSize: size).weight(weight)
    }

    /// The monospaced font. Falls back to the system monospaced font when JetBrains Mono is not registered.
    public static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(monoFamily, fixedSize: size).weight(weight)
    }

    /// PostScript name of the terminal font, for the terminal engine.
    public static let terminalFontName = "JetBrainsMono-Regular"
}

/// The type styles of the design system (`Design/design-system/api/tokens.md`, "Type"). Sizes and weights
/// are fixed; the native app may fall back to SF Pro where Inter is not registered.
public enum KovanTextStyle: Sendable {
    /// 32 / 600, JetBrains Mono, tight: onboarding and empty-state headlines.
    case display
    /// 15 / 600: pane header title.
    case title
    /// 13 / 600: group and card titles.
    case heading
    /// 13 / 400: default UI text.
    case body
    /// 13 / 500: row titles, button labels, inspector values.
    case bodyStrong
    /// 12 / 400: chips, tabs, picker labels, palette subtitles.
    case small
    /// 11.5 / 400: helper text, model line, status bar.
    case caption
    /// 11 / 600, +0.06 em, upper case: section labels.
    case overline
    /// 13 / 400 mono: terminal output and the composer input.
    case terminal
    /// 13 / 600 mono: tool names in agent output.
    case terminalStrong
    /// 11.5 / 400 mono: paths, branches, token counts, percentages.
    case monoSmall
    /// 11 / 500 mono: keyboard shortcuts.
    case kbd

    /// The font of the style.
    public var font: Font {
        switch self {
        case .display: KovanFont.mono(32, .semibold)
        case .title: KovanFont.interface(15, .semibold)
        case .heading: KovanFont.interface(13, .semibold)
        case .body: KovanFont.interface(13)
        case .bodyStrong: KovanFont.interface(13, .medium)
        case .small: KovanFont.interface(12)
        case .caption: KovanFont.interface(11.5)
        case .overline: KovanFont.interface(11, .semibold)
        case .terminal: KovanFont.mono(13)
        case .terminalStrong: KovanFont.mono(13, .semibold)
        case .monoSmall: KovanFont.mono(11.5)
        case .kbd: KovanFont.mono(11, .medium)
        }
    }

    /// Letter spacing in points (the design gives it in em).
    public var tracking: CGFloat {
        switch self {
        case .display: -0.64
        case .overline: 0.66
        default: 0
        }
    }
}

extension View {
    /// Sets the font and letter spacing of a design-system type style. Colour stays with the caller;
    /// `overline` also upper-cases its text.
    func kovanText(_ style: KovanTextStyle) -> some View {
        let language = Strings.language
        return font(style.font)
            .tracking(style.tracking)
            .textCase(style == .overline ? .uppercase : nil)
            // Upper case follows the language of the text, not that of macOS: "Bildirimler" is
            // "BİLDİRİMLER" on an English system too.
            .transformEnvironment(\.locale) { locale in
                if style == .overline, let language { locale = Locale(identifier: language) }
            }
    }
}
