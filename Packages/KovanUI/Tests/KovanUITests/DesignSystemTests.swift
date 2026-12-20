import Foundation
import KovanCore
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

@Suite("Design tokens")
struct DesignTokenTests {
    typealias Hex = KovanColor.Hex

    private static let textSurfaces: [(String, UInt32)] = [
        ("surfaceGround", Hex.surfaceGround), ("surfaceChrome", Hex.surfaceChrome),
        ("surfaceRaised", Hex.surfaceRaised), ("surfaceTile", Hex.surfaceTile),
        ("surfaceSelected", Hex.surfaceSelected),
    ]

    @Test("text inks keep 4.5:1 on every surface they are used on")
    func inkContrast() {
        let inks: [(String, UInt32)] = [
            ("inkStrong", Hex.inkStrong), ("ink", Hex.ink), ("inkSecondary", Hex.inkSecondary),
            ("inkMuted", Hex.inkMuted),
        ]
        for (inkName, ink) in inks {
            for (surfaceName, surface) in Self.textSurfaces {
                let ratio = Contrast.ratio(ink, surface)
                #expect(ratio >= 4.5, "\(inkName) on \(surfaceName) is \(ratio):1")
            }
        }
    }

    @Test("onHoney reads on honey and onAccount reads on every account colour")
    func fillContrast() {
        #expect(Contrast.ratio(Hex.onHoney, Hex.honey) >= 4.5)
        for (token, hex) in Hex.accounts {
            let ratio = Contrast.ratio(Hex.onAccount, hex)
            #expect(ratio >= 4.5, "onAccount on \(token) is \(ratio):1")
        }
    }

    @Test("status colours read on their soft pill backgrounds")
    func pillContrast() {
        let pairs: [(String, UInt32, UInt32)] = [
            ("running", Hex.statusRunning, Hex.statusRunningSoft),
            ("waiting", Hex.statusWaiting, Hex.statusWaitingSoft), ("done", Hex.statusDone, Hex.statusDoneSoft),
            ("failed", Hex.statusFailed, Hex.statusFailedSoft), ("idle", Hex.statusIdle, Hex.statusIdleSoft),
            ("honeyInk", Hex.honeyInk, Hex.honeySoft),
        ]
        for (name, ink, soft) in pairs {
            let ratio = Contrast.ratio(ink, soft)
            #expect(ratio >= 4.5, "\(name) on its soft background is \(ratio):1")
        }
    }

    @Test("control boundaries and the focus ring keep 3:1")
    func nonTextContrast() {
        #expect(Contrast.ratio(Hex.lineControl, Hex.surfaceRaised) >= 3)
        #expect(Contrast.ratio(Hex.lineControl, Hex.surfaceGround) >= 3)
        for (name, surface) in Self.textSurfaces + [("surfaceOverlay", Hex.surfaceOverlay)] {
            let ratio = Contrast.ratio(Hex.focusRing, surface)
            #expect(ratio >= 3, "focusRing on \(name) is \(ratio):1")
        }
    }

    @Test("Color is built from the hex table")
    func colorFromTable() {
        #expect(KovanColor.surfaceGround == Color(hex: Hex.surfaceGround))
        #expect(KovanColor.honey == Color(hex: 0xF2B544))
    }

    @Test("account tokens are the eight design-system colours in palette order")
    func accountTokens() {
        #expect(
            KovanColor.accountTokens == [
                "account.teal", "account.pink", "account.violet", "account.lime", "account.sky",
                "account.apricot", "account.sand", "account.sage",
            ])
        #expect(KovanColor.accountHex("account.teal") == 0x5EC8B8)
        #expect(KovanColor.accountHex("account.sky") == 0x7CC4F0)
        #expect(KovanColor.accountHex("account.apricot") == 0xF4A86A)
        #expect(KovanColor.accountHex("account.sage") == 0x9CC9A0)
        #expect(Set(KovanColor.accountTokens.map(KovanColor.accountHex)).count == 8)
    }

    @Test("legacy account tokens render as their replacements; unknown ones as grey")
    func legacyAccountTokens() {
        #expect(KovanColor.accountHex("account.peach") == KovanColor.accountHex("account.apricot"))
        #expect(KovanColor.accountHex("account.lilac") == KovanColor.accountHex("account.sage"))
        #expect(KovanColor.accountHex("account.nonsense") == Hex.inkMuted)
        #expect(KovanColor.accountHex(nil) == Hex.inkMuted)
        #expect(KovanColor.account("account.peach") == KovanColor.account("account.apricot"))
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
            #expect(Hex.purposes[purpose] != nil)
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
