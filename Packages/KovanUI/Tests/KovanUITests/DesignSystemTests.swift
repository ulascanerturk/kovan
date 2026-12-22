import AppKit
import Foundation
import KovanCore
import KovanTerminal
import SwiftUI
import Testing

@testable import KovanUI

/// WCAG 2.x helpers over `0xRRGGBB` values.
private enum Contrast {
    static func luminance(_ hex: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    static func ratio(_ first: UInt32, _ second: UInt32) -> Double {
        let (high, low) = (max(luminance(first), luminance(second)), min(luminance(first), luminance(second)))
        return (high + 0.05) / (low + 0.05)
    }
}

/// One theme of the design system, as a test argument.
enum ThemeCase: String, CaseIterable, Sendable {
    case dark, light

    var hex: KovanPalette { self == .dark ? .dark : .light }
    var terminal: TerminalAppearance { self == .dark ? TerminalTheme.dark : TerminalTheme.light }
}

extension TerminalColor {
    fileprivate var hex: UInt32 { UInt32(red) << 16 | UInt32(green) << 8 | UInt32(blue) }
}

extension NSColor {
    /// The sRGB value under the current drawing appearance.
    fileprivate var hex: UInt32? {
        usingColorSpace(.sRGB).map { color in
            let channels = [color.redComponent, color.greenComponent, color.blueComponent]
            return channels.reduce(0) { $0 << 8 | UInt32(($1 * 255).rounded()) }
        }
    }
}

@Suite("Design tokens")
struct DesignTokenTests {
    private static func textSurfaces(_ hex: KovanPalette) -> [(String, UInt32)] {
        [
            ("surfaceGround", hex.surfaceGround), ("surfaceChrome", hex.surfaceChrome),
            ("surfaceRaised", hex.surfaceRaised), ("surfaceTile", hex.surfaceTile),
            ("surfaceSelected", hex.surfaceSelected),
        ]
    }

    @Test("text inks keep 4.5:1 on every surface they are used on", arguments: ThemeCase.allCases)
    func inkContrast(theme: ThemeCase) {
        let hex = theme.hex
        let inks: [(String, UInt32)] = [
            ("inkStrong", hex.inkStrong), ("ink", hex.ink), ("inkSecondary", hex.inkSecondary),
            ("inkMuted", hex.inkMuted),
        ]
        for (inkName, ink) in inks {
            for (surfaceName, surface) in Self.textSurfaces(hex) + [("surfaceHover", hex.surfaceHover)] {
                let ratio = Contrast.ratio(ink, surface)
                #expect(ratio >= 4.5, "\(inkName) on \(surfaceName) is \(ratio):1")
            }
        }
    }

    /// Text in these colours that misses 4.5:1. The design system's value is kept (lead, 2026-12-23): the light
    /// honey ink, which the waiting status shares, on the selected row. Nothing may be added without a decision.
    private static let acceptedShortfalls: Set<String> = [
        "light honeyInk on surfaceSelected", "light statusWaiting on surfaceSelected",
    ]

    @Test("honey ink and status colours used as text keep 4.5:1, but for one named pair", arguments: ThemeCase.allCases)
    func colouredTextContrast(theme: ThemeCase) {
        let hex = theme.hex
        let inks: [(String, UInt32)] = [
            ("honeyInk", hex.honeyInk), ("statusWaiting", hex.statusWaiting), ("statusRunning", hex.statusRunning),
            ("statusDone", hex.statusDone), ("statusFailed", hex.statusFailed), ("statusIdle", hex.statusIdle),
        ]
        for (inkName, ink) in inks {
            for (surfaceName, surface) in Self.textSurfaces(hex) {
                let ratio = Contrast.ratio(ink, surface)
                if Self.acceptedShortfalls.contains("\(theme.rawValue) \(inkName) on \(surfaceName)") {
                    #expect(ratio >= 4.48 && ratio < 4.5, "the exception is no longer needed or got worse: \(ratio):1")
                } else {
                    #expect(ratio >= 4.5, "\(inkName) on \(surfaceName) is \(ratio):1")
                }
            }
        }
    }

    @Test("onHoney reads on honey and onAccount reads on every account colour", arguments: ThemeCase.allCases)
    func fillContrast(theme: ThemeCase) {
        let hex = theme.hex
        #expect(Contrast.ratio(hex.onHoney, hex.honey) >= 4.5)
        for account in hex.accounts {
            let ratio = Contrast.ratio(hex.onAccount, account.hex)
            #expect(ratio >= 4.5, "onAccount on \(account.token) is \(ratio):1")
        }
    }

    @Test("status and diff colours read on their soft backgrounds", arguments: ThemeCase.allCases)
    func pillContrast(theme: ThemeCase) {
        let hex = theme.hex
        let pairs: [(String, UInt32, UInt32)] = [
            ("running", hex.statusRunning, hex.statusRunningSoft),
            ("waiting", hex.statusWaiting, hex.statusWaitingSoft), ("done", hex.statusDone, hex.statusDoneSoft),
            ("failed", hex.statusFailed, hex.statusFailedSoft), ("idle", hex.statusIdle, hex.statusIdleSoft),
            ("honeyInk", hex.honeyInk, hex.honeySoft), ("card title", hex.honeyInk, hex.honeyWash),
            ("card text", hex.ink, hex.honeyWash), ("diff add", hex.diffAddInk, hex.diffAddBg),
            ("diff del", hex.diffDelInk, hex.diffDelBg),
        ]
        for (name, ink, soft) in pairs {
            let ratio = Contrast.ratio(ink, soft)
            #expect(ratio >= 4.5, "\(name) on its soft background is \(ratio):1")
        }
    }

    @Test("control boundaries, the focus ring and purpose icons keep 3:1", arguments: ThemeCase.allCases)
    func nonTextContrast(theme: ThemeCase) {
        let hex = theme.hex
        #expect(Contrast.ratio(hex.lineControl, hex.surfaceRaised) >= 3)
        #expect(Contrast.ratio(hex.lineControl, hex.surfaceGround) >= 3)
        for (name, surface) in Self.textSurfaces(hex) + [("surfaceOverlay", hex.surfaceOverlay)] {
            let ratio = Contrast.ratio(hex.focusRing, surface)
            #expect(ratio >= 3, "focusRing on \(name) is \(ratio):1")
        }
        for (purpose, stroke) in hex.purposes {
            for surface in [hex.surfaceTile, hex.surfaceSelected, hex.surfaceGround] {
                #expect(Contrast.ratio(stroke, surface) >= 3, "\(purpose)")
            }
        }
    }

    @Test("terminal text and cursor read on the ground, and the light ANSI colours keep 5.1:1")
    func terminalContrast() {
        for theme in ThemeCase.allCases {
            let ground = theme.hex.surfaceGround
            #expect(theme.terminal.background == TerminalColor(hex: ground))
            #expect(theme.terminal.isDark == (theme == .dark))
            #expect(Contrast.ratio(theme.terminal.foreground.hex, ground) >= 4.5)
            #expect(Contrast.ratio(theme.terminal.foreground.hex, theme.terminal.selection.hex) >= 4.5)
            #expect(Contrast.ratio(theme.terminal.cursor.hex, ground) >= 3)
            #expect(theme.terminal.ansiPalette.count == 16)
        }
        for (index, color) in TerminalTheme.light.ansiPalette.enumerated() {
            let onGround = Contrast.ratio(color.hex, KovanPalette.light.surfaceGround)
            #expect(onGround >= 5.1, "ANSI \(index) is \(onGround):1")
            let onSelection = Contrast.ratio(color.hex, TerminalTheme.light.selection.hex)
            #expect(onSelection >= 3, "ANSI \(index) on the selection is \(onSelection):1")
        }
    }

    @Test("a colour takes the value of the appearance it is drawn in, through SwiftUI and AppKit")
    @MainActor  // SwiftUI resolves a dynamic colour on the main thread and waits for it.
    func dynamicColours() throws {
        let tokens: [(Color, KeyPath<KovanPalette, UInt32>)] = [
            (KovanColor.surfaceGround, \.surfaceGround), (KovanColor.ink, \.ink), (KovanColor.honeyInk, \.honeyInk),
            (KovanColor.line, \.line),
        ]
        for theme in ThemeCase.allCases {
            let appearance = try #require(NSAppearance(named: theme == .dark ? .darkAqua : .aqua))
            #expect(appearance.isDark == (theme == .dark))
            var environment = EnvironmentValues()
            environment.colorScheme = theme == .dark ? .dark : .light
            for (color, token) in tokens {
                let expected = theme.hex[keyPath: token]
                var drawn: UInt32?
                appearance.performAsCurrentDrawingAppearance { drawn = NSColor(color).hex }
                #expect(drawn == expected)
                let resolved = color.resolve(in: environment)
                #expect(abs(Double(resolved.red) - Double((expected >> 16) & 0xFF) / 255) < 0.005)
                #expect(abs(Double(resolved.blue) - Double(expected & 0xFF) / 255) < 0.005)
            }
        }
    }

    @Test("honey used as ink is the brand colour in the dark theme only")
    func honeyInk() {
        #expect(KovanPalette.dark.honeyInk == KovanPalette.dark.honey)
        #expect(KovanPalette.light.honeyInk != KovanPalette.light.honey)
    }

    @Test("account tokens are the eight design-system colours in palette order")
    func accountTokens() {
        #expect(
            KovanColor.accountTokens == [
                "account.teal", "account.pink", "account.violet", "account.lime", "account.sky",
                "account.apricot", "account.sand", "account.sage",
            ])
        #expect(KovanPalette.light.accounts.map(\.token) == KovanColor.accountTokens)
        #expect(KovanPalette.dark.accountHex("account.teal") == 0x5EC8B8)
        #expect(KovanPalette.dark.accountHex("account.sage") == 0x9CC9A0)
        #expect(KovanPalette.light.accountHex("account.teal") == 0x2E9C8C)
        for theme in ThemeCase.allCases {
            #expect(Set(KovanColor.accountTokens.map(theme.hex.accountHex)).count == 8)
        }
    }

    @Test("legacy account tokens render as their replacements; unknown ones as grey", arguments: ThemeCase.allCases)
    func legacyAccountTokens(theme: ThemeCase) {
        let hex = theme.hex
        #expect(hex.accountHex("account.peach") == hex.accountHex("account.apricot"))
        #expect(hex.accountHex("account.lilac") == hex.accountHex("account.sage"))
        #expect(hex.accountHex("account.nonsense") == hex.inkMuted)
        #expect(hex.accountHex(nil) == hex.inkMuted)
        #expect(KovanColor.account("account.peach") == KovanColor.account("account.apricot"))
        #expect(KovanColor.account("account.lilac") == KovanColor.account("account.sage"))
        #expect(KovanColor.account("account.nonsense") == KovanColor.inkMuted)
    }

    @Test("every status maps to one colour and one shape; waiting states share the hexagon")
    func statusMapping() {
        #expect(StatusShape(.awaitingApproval) == .waiting)
        #expect(StatusShape(.awaitingInput) == .waiting)
        #expect(StatusShape(.running) == .running)
        #expect(StatusShape(.completed) == .done)
        #expect(StatusShape(.failed) == .failed)
        #expect(StatusShape(.idle) == .idle)
        #expect(KovanColor.status(.awaitingApproval) == KovanColor.status(.awaitingInput))
        #expect(KovanColor.status(.running) == KovanColor.statusRunning)
    }

    @Test("every purpose has an icon colour")
    func purposeColours() {
        for purpose in Purpose.allCases {
            #expect(KovanPalette.dark.purposes[purpose] != nil)
            #expect(KovanPalette.light.purposes[purpose] != nil)
        }
    }
}

@Suite("Icon set")
struct IconSetTests {
    private static let uiIcons: Set<String> = [
        "account", "bell", "check", "chevronDown", "chevronRight", "clock", "close", "copy", "external", "filter",
        "folder", "folderPlus", "gitBranch", "hive", "inspector", "key", "model", "more", "play", "plus", "restart",
        "search", "send", "settings", "shieldAlert", "sidebar", "splitHorizontal", "splitVertical", "stop",
    ]

    @Test("the set holds the 29 UI icons of the design, the 9 purpose icons and the pause glyph added for F7-UI-02")
    func inventory() {
        let names = Set(KovanIcon.allCases.map(\.rawValue))
        #expect(Self.uiIcons.count == 29)
        #expect(Self.uiIcons.isSubset(of: names))
        for purpose in Purpose.allCases {
            #expect(names.contains(purpose.rawValue))
        }
        #expect(names.contains("pause"))
        #expect(names.count == 29 + 9 + 1)
    }

    @Test("every icon path parses to a non-empty path inside the 24 grid", arguments: KovanIcon.allCases)
    func pathInsideGrid(icon: KovanIcon) {
        let bounds = icon.path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).boundingRect
        #expect(!bounds.isNull && !bounds.isEmpty)
        #expect(bounds.minX >= 0 && bounds.minY >= 0)
        #expect(bounds.maxX <= 24 && bounds.maxY <= 24)
    }

    @Test("only the three-dot icon is drawn filled")
    func filledIcons() {
        #expect(KovanIcon.allCases.filter(\.isFilled) == [.more])
    }

    @Test("an icon scales into any square")
    func scaling() {
        let small = KovanIcon.search.path(in: CGRect(x: 0, y: 0, width: 12, height: 12)).boundingRect
        let full = KovanIcon.search.path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).boundingRect
        #expect(abs(small.width * 2 - full.width) < 0.01)
    }
}

@Suite("Component metrics")
struct ComponentMetricsTests {
    @Test("account badge sizes follow the design system")
    func badgeMetrics() {
        #expect(AccountBadge.metrics(for: 14) == (9, 4))
        #expect(AccountBadge.metrics(for: 16) == (9.5, 4))
        #expect(AccountBadge.metrics(for: 18) == (10, 5))
        #expect(AccountBadge.metrics(for: 28) == (13, 7))
    }

    @Test("the lockup never gets narrower than 80 points")
    func lockupMinimum() {
        #expect(KovanLockup.minimumWidth == 80)
    }

    @Test("metrics forward to the size scale")
    func sizeScale() {
        #expect(KovanMetrics.titlebarHeight == KovanSize.titlebar)
        #expect(KovanMetrics.sidebarWidth == 288)
        #expect(KovanMetrics.inspectorWidth == 300)
        #expect(KovanMetrics.tabStripHeight == 40)
        #expect(KovanMetrics.statusBarHeight == 28)
    }
}
