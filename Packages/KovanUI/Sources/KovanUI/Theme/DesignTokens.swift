import KovanCore
import SwiftUI

/// Colours of the dark theme, named after the Kovan design system (`Design/design-system/api/tokens.md`).
/// Views use these names; no view carries a literal colour. The light theme is a second value set under
/// the same names (phase 3).
public enum KovanColor {
    /// The raw `0xRRGGBB` values of the tokens. Unit tests compute contrast ratios from this table.
    public enum Hex {
        // Surfaces
        /// Terminal output and main content ground.
        public static let surfaceGround: UInt32 = 0x0E0F12
        /// Window chrome: title bar, sidebar, tab strip, inspector, status bar.
        public static let surfaceChrome: UInt32 = 0x121316
        /// Inputs, picker buttons, search field.
        public static let surfaceRaised: UInt32 = 0x15171A
        /// Command palette and popovers.
        public static let surfaceOverlay: UInt32 = 0x16181B
        /// Purpose-icon tiles, kbd chips, code wells.
        public static let surfaceTile: UInt32 = 0x1C1E22
        /// Hover background.
        public static let surfaceHover: UInt32 = 0x1A1C20
        /// Selected row, active chip, selected tile.
        public static let surfaceSelected: UInt32 = 0x22252B

        // Lines
        /// Dividers inside a region.
        public static let lineSubtle: UInt32 = 0x1E2024
        /// Dividers between window regions.
        public static let line: UInt32 = 0x24262B
        /// Borders of buttons and cards.
        public static let lineStrong: UInt32 = 0x2A2C31
        /// Border of a selected chip, tab, row or tile.
        public static let lineSelected: UInt32 = 0x4A4D55
        /// Boundary of text inputs (3:1 on raised and ground).
        public static let lineControl: UInt32 = 0x60646C

        // Ink
        /// Pane titles, active tab.
        public static let inkStrong: UInt32 = 0xF3F1EC
        /// Body and row titles.
        public static let ink: UInt32 = 0xECEAE4
        /// Secondary text.
        public static let inkSecondary: UInt32 = 0xA8A6A0
        /// Labels, counts, shortcuts.
        public static let inkMuted: UInt32 = 0x8F8D87
        /// Decorative glyphs only.
        public static let inkDisabled: UInt32 = 0x5F5D59

        // Honey
        /// The brand colour.
        public static let honey: UInt32 = 0xF2B544
        /// Border of a honey fill.
        public static let honeyEdge: UInt32 = 0xF2B544
        /// Honey as text or icon.
        public static let honeyInk: UInt32 = 0xF2B544
        /// Tint behind honey-ink text.
        public static let honeySoft: UInt32 = 0x2A2418
        /// Background of the approval card.
        public static let honeyWash: UInt32 = 0x1A1710
        /// Border of the approval card.
        public static let honeyLine: UInt32 = 0x5A4A22
        /// Text and icons on a honey fill.
        public static let onHoney: UInt32 = 0x1A1407
        /// Letter inside an account badge.
        public static let onAccount: UInt32 = 0x0E0F12
        /// Keyboard focus ring.
        public static let focusRing: UInt32 = 0xF2B544

        // Status
        /// Agent is working.
        public static let statusRunning: UInt32 = 0x7DD3A8
        /// Pill background of a running agent.
        public static let statusRunningSoft: UInt32 = 0x16271F
        /// Agent needs approval or input.
        public static let statusWaiting: UInt32 = 0xF2B544
        /// Pill background of a waiting agent.
        public static let statusWaitingSoft: UInt32 = 0x2A2418
        /// Turn finished, not yet seen.
        public static let statusDone: UInt32 = 0x8AB4F8
        /// Pill background of a finished turn.
        public static let statusDoneSoft: UInt32 = 0x182233
        /// Turn or command failed.
        public static let statusFailed: UInt32 = 0xF28B82
        /// Pill background of a failure.
        public static let statusFailedSoft: UInt32 = 0x2E1A19
        /// Nothing to report.
        public static let statusIdle: UInt32 = 0xA8A6A0
        /// Pill background of an idle session.
        public static let statusIdleSoft: UInt32 = 0x1F2023

        // Purpose icon strokes
        /// Stroke colour of each purpose icon.
        public static let purposes: [Purpose: UInt32] = [
            .code: 0x8AB4F8, .review: 0xC7A6F5, .test: 0x7DD3A8, .debug: 0xF28B82, .docs: 0xE8D48A,
            .deploy: 0x6FD0E0, .refactor: 0xF5B97A, .research: 0xB8C0CC, .shell: 0xA8A6A0,
        ]

        // Accounts
        /// Account colour tokens in palette order, with their fill colour.
        public static let accounts: [(token: String, hex: UInt32)] = [
            ("account.teal", 0x5EC8B8), ("account.pink", 0xEE8FB5), ("account.violet", 0xA99BF5),
            ("account.lime", 0xC3D66B), ("account.sky", 0x7CC4F0), ("account.apricot", 0xF4A86A),
            ("account.sand", 0xD9C38A), ("account.sage", 0x9CC9A0),
        ]

        // Terminal and diff
        /// Gutter glyphs in terminal output.
        public static let termGutter: UInt32 = 0x6E6C67
        /// Added diff line text.
        public static let diffAddInk: UInt32 = 0xB4EBCB
        /// Added diff line background.
        public static let diffAddBg: UInt32 = 0x172720
        /// Removed diff line text.
        public static let diffDelInk: UInt32 = 0xF6B7B1
        /// Removed diff line background.
        public static let diffDelBg: UInt32 = 0x2A1A1A
    }

    // MARK: Surfaces

    /// Terminal output and main content ground.
    public static let surfaceGround = Color(hex: Hex.surfaceGround)
    /// Window chrome: title bar, sidebar, tab strip, inspector, status bar.
    public static let surfaceChrome = Color(hex: Hex.surfaceChrome)
    /// Inputs, picker buttons, search field.
    public static let surfaceRaised = Color(hex: Hex.surfaceRaised)
    /// Command palette and popovers.
    public static let surfaceOverlay = Color(hex: Hex.surfaceOverlay)
    /// Purpose-icon tiles, kbd chips, code wells.
    public static let surfaceTile = Color(hex: Hex.surfaceTile)
    /// Hover background.
    public static let surfaceHover = Color(hex: Hex.surfaceHover)
    /// Selected row, active chip, selected tile.
    public static let surfaceSelected = Color(hex: Hex.surfaceSelected)

    // MARK: Lines

    /// Dividers inside a region.
    public static let lineSubtle = Color(hex: Hex.lineSubtle)
    /// Dividers between window regions.
    public static let line = Color(hex: Hex.line)
    /// Borders of buttons and cards.
    public static let lineStrong = Color(hex: Hex.lineStrong)
    /// Border of a selected chip, tab, row or tile.
    public static let lineSelected = Color(hex: Hex.lineSelected)
    /// Boundary of text inputs.
    public static let lineControl = Color(hex: Hex.lineControl)

    // MARK: Ink

    /// Pane titles, active tab.
    public static let inkStrong = Color(hex: Hex.inkStrong)
    /// Body and row titles.
    public static let ink = Color(hex: Hex.ink)
    /// Secondary text.
    public static let inkSecondary = Color(hex: Hex.inkSecondary)
    /// Labels, counts, shortcuts.
    public static let inkMuted = Color(hex: Hex.inkMuted)
    /// Decorative glyphs only, never readable text.
    public static let inkDisabled = Color(hex: Hex.inkDisabled)

    // MARK: Honey, fills and focus

    /// The brand colour: fill of the one primary action per view.
    public static let honey = Color(hex: Hex.honey)
    /// Border of a honey fill.
    public static let honeyEdge = Color(hex: Hex.honeyEdge)
    /// Honey as text or icon.
    public static let honeyInk = Color(hex: Hex.honeyInk)
    /// Tint behind honey-ink text.
    public static let honeySoft = Color(hex: Hex.honeySoft)
    /// Background of the approval card.
    public static let honeyWash = Color(hex: Hex.honeyWash)
    /// Border of the approval card.
    public static let honeyLine = Color(hex: Hex.honeyLine)
    /// Text and icons on a honey fill.
    public static let onHoney = Color(hex: Hex.onHoney)
    /// Letter inside an account badge.
    public static let onAccount = Color(hex: Hex.onAccount)
    /// Keyboard focus ring.
    public static let focusRing = Color(hex: Hex.focusRing)
    /// The dimmed backdrop behind the palette and sheets: `rgba(5, 6, 8, 0.62)`.
    public static let scrim = Color(hex: 0x050608, opacity: 0.62)

    // MARK: Status

    /// Agent is working.
    public static let statusRunning = Color(hex: Hex.statusRunning)
    /// Pill background of a running agent.
    public static let statusRunningSoft = Color(hex: Hex.statusRunningSoft)
    /// Agent needs approval or input.
    public static let statusWaiting = Color(hex: Hex.statusWaiting)
    /// Pill background of a waiting agent.
    public static let statusWaitingSoft = Color(hex: Hex.statusWaitingSoft)
    /// Turn finished, not yet seen.
    public static let statusDone = Color(hex: Hex.statusDone)
    /// Pill background of a finished turn.
    public static let statusDoneSoft = Color(hex: Hex.statusDoneSoft)
    /// Turn or command failed.
    public static let statusFailed = Color(hex: Hex.statusFailed)
    /// Pill background of a failure.
    public static let statusFailedSoft = Color(hex: Hex.statusFailedSoft)
    /// Nothing to report.
    public static let statusIdle = Color(hex: Hex.statusIdle)
    /// Pill background of an idle session.
    public static let statusIdleSoft = Color(hex: Hex.statusIdleSoft)

    // MARK: Terminal and diff

    /// Gutter glyphs in terminal output.
    public static let termGutter = Color(hex: Hex.termGutter)
    /// Added diff line text.
    public static let diffAddInk = Color(hex: Hex.diffAddInk)
    /// Added diff line background.
    public static let diffAddBg = Color(hex: Hex.diffAddBg)
    /// Removed diff line text.
    public static let diffDelInk = Color(hex: Hex.diffDelInk)
    /// Removed diff line background.
    public static let diffDelBg = Color(hex: Hex.diffDelBg)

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
        Color(hex: Hex.purposes[purpose] ?? Hex.inkSecondary)
    }

    /// The raw value behind an account colour token such as `account.teal`.
    ///
    /// Profiles stored before the design-system palette may still hold `account.peach` (rendered as
    /// `account.apricot`) or `account.lilac` (rendered as `account.sage`); there is no database
    /// migration, the mapping happens here. An unknown token or `nil` yields a neutral grey.
    public static func accountHex(_ token: String?) -> UInt32 {
        let resolved =
            switch token {
            case "account.peach": "account.apricot"
            case "account.lilac": "account.sage"
            default: token
            }
        return Hex.accounts.first { $0.token == resolved }?.hex ?? Hex.inkMuted
    }

    /// The colour behind an account colour token; grey for an unknown token (see ``accountHex(_:)``).
    public static func account(_ token: String?) -> Color {
        Color(hex: accountHex(token))
    }

    /// The account colour tokens a profile can use, in palette order.
    public static let accountTokens = Hex.accounts.map(\.token)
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
        shadow(color: .black.opacity(0.55), radius: 32, y: 24)
            .shadow(color: .black.opacity(0.40), radius: 4, y: 2)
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
}
