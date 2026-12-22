import AppKit
import KovanCore
import SwiftUI

/// The colours of the interface, named after the Kovan design system (`Design/design-system/api/tokens.md`).
/// Views use these names; no view carries a literal colour. Every colour is dynamic: it takes its value from
/// ``KovanPalette/dark`` or ``KovanPalette/light`` by the appearance it is drawn in.
public enum KovanColor {
    // MARK: Surfaces

    /// Terminal output and main content ground.
    public static let surfaceGround = Color(token: \.surfaceGround)
    /// Window chrome: title bar, sidebar, tab strip, inspector, status bar.
    public static let surfaceChrome = Color(token: \.surfaceChrome)
    /// Inputs, picker buttons, search field.
    public static let surfaceRaised = Color(token: \.surfaceRaised)
    /// Command palette and popovers.
    public static let surfaceOverlay = Color(token: \.surfaceOverlay)
    /// Purpose-icon tiles, kbd chips, code wells.
    public static let surfaceTile = Color(token: \.surfaceTile)
    /// Hover background.
    public static let surfaceHover = Color(token: \.surfaceHover)
    /// Selected row, active chip, selected tile.
    public static let surfaceSelected = Color(token: \.surfaceSelected)

    // MARK: Lines

    /// Dividers inside a region.
    public static let lineSubtle = Color(token: \.lineSubtle)
    /// Dividers between window regions.
    public static let line = Color(token: \.line)
    /// Borders of buttons and cards.
    public static let lineStrong = Color(token: \.lineStrong)
    /// Border of a selected chip, tab, row or tile.
    public static let lineSelected = Color(token: \.lineSelected)
    /// Boundary of text inputs.
    public static let lineControl = Color(token: \.lineControl)

    // MARK: Ink

    /// Pane titles, active tab.
    public static let inkStrong = Color(token: \.inkStrong)
    /// Body and row titles.
    public static let ink = Color(token: \.ink)
    /// Secondary text.
    public static let inkSecondary = Color(token: \.inkSecondary)
    /// Labels, counts, shortcuts.
    public static let inkMuted = Color(token: \.inkMuted)
    /// Decorative glyphs only, never readable text.
    public static let inkDisabled = Color(token: \.inkDisabled)

    // MARK: Honey, fills and focus

    /// The brand colour: fill of the one primary action per view.
    public static let honey = Color(token: \.honey)
    /// Border of a honey fill.
    public static let honeyEdge = Color(token: \.honeyEdge)
    /// Honey as text or icon.
    public static let honeyInk = Color(token: \.honeyInk)
    /// Tint behind honey-ink text.
    public static let honeySoft = Color(token: \.honeySoft)
    /// Background of the approval card.
    public static let honeyWash = Color(token: \.honeyWash)
    /// Border of the approval card.
    public static let honeyLine = Color(token: \.honeyLine)
    /// Text and icons on a honey fill.
    public static let onHoney = Color(token: \.onHoney)
    /// Letter inside an account badge.
    public static let onAccount = Color(token: \.onAccount)
    /// Keyboard focus ring.
    public static let focusRing = Color(token: \.focusRing)
    /// The dimmed backdrop behind the palette and sheets.
    public static let scrim = Color(dark: 0x050608, light: 0x1A1814, darkOpacity: 0.62, lightOpacity: 0.32)
    /// The wide layer of the overlay shadow (`shadow-overlay`).
    static let shadowFar = Color(dark: 0x000000, light: 0x1A1814, darkOpacity: 0.55, lightOpacity: 0.18)
    /// The near layer of the overlay shadow.
    static let shadowNear = Color(dark: 0x000000, light: 0x1A1814, darkOpacity: 0.40, lightOpacity: 0.10)

    // MARK: Status

    /// Agent is working.
    public static let statusRunning = Color(token: \.statusRunning)
    /// Pill background of a running agent.
    public static let statusRunningSoft = Color(token: \.statusRunningSoft)
    /// Agent needs approval or input.
    public static let statusWaiting = Color(token: \.statusWaiting)
    /// Pill background of a waiting agent.
    public static let statusWaitingSoft = Color(token: \.statusWaitingSoft)
    /// Turn finished, not yet seen.
    public static let statusDone = Color(token: \.statusDone)
    /// Pill background of a finished turn.
    public static let statusDoneSoft = Color(token: \.statusDoneSoft)
    /// Turn or command failed.
    public static let statusFailed = Color(token: \.statusFailed)
    /// Pill background of a failure.
    public static let statusFailedSoft = Color(token: \.statusFailedSoft)
    /// Nothing to report.
    public static let statusIdle = Color(token: \.statusIdle)
    /// Pill background of an idle session.
    public static let statusIdleSoft = Color(token: \.statusIdleSoft)

    // MARK: Terminal and diff

    /// Gutter glyphs in terminal output.
    public static let termGutter = Color(token: \.termGutter)
    /// Added diff line text.
    public static let diffAddInk = Color(token: \.diffAddInk)
    /// Added diff line background.
    public static let diffAddBg = Color(token: \.diffAddBg)
    /// Removed diff line text.
    public static let diffDelInk = Color(token: \.diffDelInk)
    /// Removed diff line background.
    public static let diffDelBg = Color(token: \.diffDelBg)

    // MARK: Lookups

    /// The colour of a status shape or text on its pill.
    public static func status(_ status: SessionStatus) -> Color {
        switch status {
        case .running, .starting: statusRunning
        case .awaitingApproval, .awaitingInput: statusWaiting
        case .completed: statusDone
        case .failed: statusFailed
        case .idle, .exited: statusIdle
        }
    }

    /// The `-soft` pill background of a status.
    public static func statusSoft(_ status: SessionStatus) -> Color {
        switch status {
        case .running, .starting: statusRunningSoft
        case .awaitingApproval, .awaitingInput: statusWaitingSoft
        case .completed: statusDoneSoft
        case .failed: statusFailedSoft
        case .idle, .exited: statusIdleSoft
        }
    }

    /// The icon colour of a purpose.
    public static func purpose(_ purpose: Purpose) -> Color {
        purposeColors[purpose] ?? inkSecondary
    }

    /// The colour behind an account colour token; grey for an unknown token (see
    /// ``KovanPalette/accountHex(_:)``).
    public static func account(_ token: String?) -> Color {
        switch token {
        case "account.peach": accountColors["account.apricot"] ?? inkMuted
        case "account.lilac": accountColors["account.sage"] ?? inkMuted
        default: token.flatMap { accountColors[$0] } ?? inkMuted
        }
    }

    // Made once: two dynamic colours are equal only when they are the same object, and views compare theirs.
    private static let purposeColors: [Purpose: Color] = Dictionary(
        uniqueKeysWithValues: Purpose.allCases.map { purpose in
            let color = Color(
                dark: KovanPalette.dark.purposes[purpose] ?? KovanPalette.dark.inkSecondary,
                light: KovanPalette.light.purposes[purpose] ?? KovanPalette.light.inkSecondary)
            return (purpose, color)
        })
    private static let accountColors: [String: Color] = Dictionary(
        uniqueKeysWithValues: accountTokens.map { token in
            (token, Color(dark: KovanPalette.dark.accountHex(token), light: KovanPalette.light.accountHex(token)))
        })

    /// The account colour tokens a profile can use, in palette order.
    public static let accountTokens = KovanPalette.dark.accounts.map(\.token)
}

/// The 4-point spacing scale (`space-*`).
public enum KovanSpace {
    /// 4 pt.
    public static let s1: CGFloat = 4
    /// 8 pt.
    public static let s2: CGFloat = 8
    /// 12 pt.
    public static let s3: CGFloat = 12
    /// 16 pt.
    public static let s4: CGFloat = 16
    /// 20 pt.
    public static let s5: CGFloat = 20
    /// 24 pt.
    public static let s6: CGFloat = 24
    /// 32 pt.
    public static let s8: CGFloat = 32
    /// 48 pt.
    public static let s12: CGFloat = 48
}

/// Corner radii (`radius-*`).
public enum KovanRadius {
    /// 4 pt: 14 pt badge, kbd.
    public static let xs: CGFloat = 4
    /// 6 pt: small icon buttons, group header.
    public static let sm: CGFloat = 6
    /// 8 pt: buttons, inputs, rows, tiles, tabs.
    public static let md: CGFloat = 8
    /// 10 pt: composer, approval card.
    public static let lg: CGFloat = 10
    /// 14 pt: command palette, sheets.
    public static let xl: CGFloat = 14
    /// Fully rounded: chips and pills.
    public static let pill: CGFloat = 999
}

/// Component and region sizes (`size-*`), in points.
public enum KovanSize {
    /// Account badge in rows and tabs.
    public static let badge: CGFloat = 14
    /// Default UI icon.
    public static let icon: CGFloat = 16
    /// Purpose tile in sidebar rows.
    public static let tile: CGFloat = 30
    /// Filter chips and small icon buttons.
    public static let controlSm: CGFloat = 28
    /// Buttons, search field, tabs.
    public static let control: CGFloat = 32
    /// Picker buttons in the pane header.
    public static let controlLg: CGFloat = 36
    /// Composer field and palette search row.
    public static let field: CGFloat = 44
    /// Title bar height.
    public static let titlebar: CGFloat = 48
    /// Tab strip height.
    public static let tabstrip: CGFloat = 40
    /// Status bar height.
    public static let statusbar: CGFloat = 28
    /// Default sidebar width.
    public static let sidebar: CGFloat = 288
    /// Inspector width.
    public static let inspector: CGFloat = 300
}

extension View {
    /// The two-layer overlay shadow of the design system (`shadow-overlay`). Only the command palette and
    /// popovers carry a shadow; everything else is separated by lines.
    func kovanOverlayShadow() -> some View {
        shadow(color: KovanColor.shadowFar, radius: 32, y: 24)
            .shadow(color: KovanColor.shadowNear, radius: 4, y: 2)
    }
}

/// Sizes of the window regions, in points.
public enum KovanMetrics {
    /// Height of the title bar.
    public static let titlebarHeight: CGFloat = KovanSize.titlebar
    /// Default, minimum and maximum width of the sidebar.
    public static let sidebarWidth: CGFloat = KovanSize.sidebar
    /// Minimum width of the sidebar.
    public static let sidebarMinWidth: CGFloat = 220
    /// Maximum width of the sidebar.
    public static let sidebarMaxWidth: CGFloat = 420
    /// Default width of the inspector.
    public static let inspectorWidth: CGFloat = KovanSize.inspector
    /// Minimum width of the inspector when it is resized.
    public static let inspectorMinWidth: CGFloat = 260
    /// Maximum width of the inspector when it is resized.
    public static let inspectorMaxWidth: CGFloat = 420
    /// Height of the tab strip.
    public static let tabStripHeight: CGFloat = KovanSize.tabstrip
    /// Height of the pane header.
    public static let paneHeaderHeight: CGFloat = 64
    /// Height of the status bar.
    public static let statusBarHeight: CGFloat = KovanSize.statusbar
    /// Width of the command palette panel.
    public static let paletteWidth: CGFloat = 640
    /// Gap between the top of the window and the palette panel.
    public static let paletteTopInset: CGFloat = 56
    /// Corner radius of the palette panel.
    public static let paletteRadius: CGFloat = KovanRadius.xl
    /// Height of the palette's search row.
    public static let paletteSearchHeight: CGFloat = 56
    /// Height of the palette's target strip and footer.
    public static let paletteBarHeight: CGFloat = 40
    /// Largest height of the palette's result list.
    public static let paletteListMaxHeight: CGFloat = 376
    /// Height of the composer field with one line of text.
    public static let composerFieldHeight: CGFloat = KovanSize.field
    /// Corner radius of the composer field.
    public static let composerRadius: CGFloat = KovanRadius.lg
    /// Side of the composer's send button.
    public static let composerSendSize: CGFloat = KovanSize.control
    /// Largest number of text lines the composer grows to.
    public static let composerMaxLines = 5
    /// The side assistant's input grows to this many lines, then scrolls.
    public static let assistantInputMaxLines = 10
    /// Padding around the terminal grid.
    public static let terminalInsets = EdgeInsets(top: 20, leading: 24, bottom: 12, trailing: 24)
}

extension Color {
    /// Creates an sRGB colour from a `0xRRGGBB` value.
    public init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }

    /// A colour that takes one of two sRGB values by the appearance it is drawn in.
    init(dark: UInt32, light: UInt32, darkOpacity: Double = 1, lightOpacity: Double = 1) {
        let darkColor = NSColor(hex: dark, opacity: darkOpacity)
        let lightColor = NSColor(hex: light, opacity: lightOpacity)
        self.init(nsColor: NSColor(name: nil) { $0.isDark ? darkColor : lightColor })
    }

    /// The colour of a design token in both themes.
    init(token: KeyPath<KovanPalette, UInt32>) {
        self.init(dark: KovanPalette.dark[keyPath: token], light: KovanPalette.light[keyPath: token])
    }
}

extension NSColor {
    /// Creates an sRGB colour from a `0xRRGGBB` value.
    convenience init(hex: UInt32, opacity: Double = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: opacity)
    }
}

extension NSAppearance {
    /// Whether this is a dark appearance, high-contrast variants included.
    public var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}
