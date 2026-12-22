import KovanCore

/// The raw `0xRRGGBB` values of the design system's colour tokens for one theme
/// (`Design/design-system/api/tokens.md`). Views use ``KovanColor``, which picks the palette of the appearance
/// they are drawn in; the terminal, the editor and the contrast tests read the values directly.
public struct KovanPalette: Sendable {
    /// An account colour token and its fill colour.
    public struct Account: Sendable {
        /// The token a profile stores, such as `account.teal`.
        public let token: String
        /// The fill colour.
        public let hex: UInt32
    }

    /// Terminal output and main content ground.
    public let surfaceGround: UInt32
    /// Window chrome: title bar, sidebar, tab strip, inspector, status bar.
    public let surfaceChrome: UInt32
    /// Inputs, picker buttons, search field.
    public let surfaceRaised: UInt32
    /// Command palette and popovers.
    public let surfaceOverlay: UInt32
    /// Purpose-icon tiles, kbd chips, code wells.
    public let surfaceTile: UInt32
    /// Hover background.
    public let surfaceHover: UInt32
    /// Selected row, active chip, selected tile.
    public let surfaceSelected: UInt32
    /// Dividers inside a region.
    public let lineSubtle: UInt32
    /// Dividers between window regions.
    public let line: UInt32
    /// Borders of buttons and cards.
    public let lineStrong: UInt32
    /// Border of a selected chip, tab, row or tile.
    public let lineSelected: UInt32
    /// Boundary of text inputs (3:1 on raised and ground).
    public let lineControl: UInt32
    /// Pane titles, active tab.
    public let inkStrong: UInt32
    /// Body and row titles.
    public let ink: UInt32
    /// Secondary text.
    public let inkSecondary: UInt32
    /// Labels, counts, shortcuts.
    public let inkMuted: UInt32
    /// Decorative glyphs only.
    public let inkDisabled: UInt32
    /// The brand colour.
    public let honey: UInt32
    /// Border of a honey fill.
    public let honeyEdge: UInt32
    /// Honey as text or icon.
    public let honeyInk: UInt32
    /// Tint behind honey-ink text.
    public let honeySoft: UInt32
    /// Background of the approval card.
    public let honeyWash: UInt32
    /// Border of the approval card.
    public let honeyLine: UInt32
    /// Text and icons on a honey fill.
    public let onHoney: UInt32
    /// Letter inside an account badge.
    public let onAccount: UInt32
    /// Keyboard focus ring.
    public let focusRing: UInt32
    /// Agent is working.
    public let statusRunning: UInt32
    /// Pill background of a running agent.
    public let statusRunningSoft: UInt32
    /// Agent needs approval or input.
    public let statusWaiting: UInt32
    /// Pill background of a waiting agent.
    public let statusWaitingSoft: UInt32
    /// Turn finished, not yet seen.
    public let statusDone: UInt32
    /// Pill background of a finished turn.
    public let statusDoneSoft: UInt32
    /// Turn or command failed.
    public let statusFailed: UInt32
    /// Pill background of a failure.
    public let statusFailedSoft: UInt32
    /// Nothing to report.
    public let statusIdle: UInt32
    /// Pill background of an idle session.
    public let statusIdleSoft: UInt32
    /// Gutter glyphs in terminal output.
    public let termGutter: UInt32
    /// Added diff line text.
    public let diffAddInk: UInt32
    /// Added diff line background.
    public let diffAddBg: UInt32
    /// Removed diff line text.
    public let diffDelInk: UInt32
    /// Removed diff line background.
    public let diffDelBg: UInt32
    /// Stroke colour of each purpose icon.
    public let purposes: [Purpose: UInt32]
    /// Account colour tokens in palette order, with their fill colour.
    public let accounts: [Account]

    /// The palette of a theme.
    public static func of(isDark: Bool) -> KovanPalette { isDark ? dark : light }

    /// The raw value behind an account colour token such as `account.teal`.
    ///
    /// Profiles stored before the design-system palette may still hold `account.peach` (rendered as
    /// `account.apricot`) or `account.lilac` (rendered as `account.sage`); there is no database
    /// migration, the mapping happens here. An unknown token or `nil` yields a neutral grey.
    public func accountHex(_ token: String?) -> UInt32 {
        let resolved =
            switch token {
            case "account.peach": "account.apricot"
            case "account.lilac": "account.sage"
            default: token
            }
        return accounts.first { $0.token == resolved }?.hex ?? inkMuted
    }
}

extension KovanPalette {
    /// The dark theme, the design system's primary one.
    public static let dark = KovanPalette(
        surfaceGround: 0x0E0F12,
        surfaceChrome: 0x121316,
        surfaceRaised: 0x15171A,
        surfaceOverlay: 0x16181B,
        surfaceTile: 0x1C1E22,
        surfaceHover: 0x1A1C20,
        surfaceSelected: 0x22252B,
        lineSubtle: 0x1E2024,
        line: 0x24262B,
        lineStrong: 0x2A2C31,
        lineSelected: 0x4A4D55,
        lineControl: 0x60646C,
        inkStrong: 0xF3F1EC,
        ink: 0xECEAE4,
        inkSecondary: 0xA8A6A0,
        inkMuted: 0x8F8D87,
        inkDisabled: 0x5F5D59,
        honey: 0xF2B544,
        honeyEdge: 0xF2B544,
        honeyInk: 0xF2B544,
        honeySoft: 0x2A2418,
        honeyWash: 0x1A1710,
        honeyLine: 0x5A4A22,
        onHoney: 0x1A1407,
        onAccount: 0x0E0F12,
        focusRing: 0xF2B544,
        statusRunning: 0x7DD3A8,
        statusRunningSoft: 0x16271F,
        statusWaiting: 0xF2B544,
        statusWaitingSoft: 0x2A2418,
        statusDone: 0x8AB4F8,
        statusDoneSoft: 0x182233,
        statusFailed: 0xF28B82,
        statusFailedSoft: 0x2E1A19,
        statusIdle: 0xA8A6A0,
        statusIdleSoft: 0x1F2023,
        termGutter: 0x6E6C67,
        diffAddInk: 0xB4EBCB,
        diffAddBg: 0x172720,
        diffDelInk: 0xF6B7B1,
        diffDelBg: 0x2A1A1A,
        purposes: [
            .code: 0x8AB4F8,
            .review: 0xC7A6F5,
            .test: 0x7DD3A8,
            .debug: 0xF28B82,
            .docs: 0xE8D48A,
            .deploy: 0x6FD0E0,
            .refactor: 0xF5B97A,
            .research: 0xB8C0CC,
            .shell: 0xA8A6A0,
        ],
        accounts: [
            Account(token: "account.teal", hex: 0x5EC8B8),
            Account(token: "account.pink", hex: 0xEE8FB5),
            Account(token: "account.violet", hex: 0xA99BF5),
            Account(token: "account.lime", hex: 0xC3D66B),
            Account(token: "account.sky", hex: 0x7CC4F0),
            Account(token: "account.apricot", hex: 0xF4A86A),
            Account(token: "account.sand", hex: 0xD9C38A),
            Account(token: "account.sage", hex: 0x9CC9A0),
        ])

    /// The light theme.
    public static let light = KovanPalette(
        surfaceGround: 0xFAF8F3,
        surfaceChrome: 0xF3F0E8,
        surfaceRaised: 0xFFFFFF,
        surfaceOverlay: 0xFFFFFF,
        surfaceTile: 0xECE8DE,
        surfaceHover: 0xEDE9E0,
        surfaceSelected: 0xE5E0D2,
        lineSubtle: 0xE6E1D5,
        line: 0xDCD6C8,
        lineStrong: 0xCFC8B8,
        lineSelected: 0xA39C8C,
        lineControl: 0x857E70,
        inkStrong: 0x0F0E0B,
        ink: 0x1A1814,
        inkSecondary: 0x4F4B43,
        inkMuted: 0x5F5A50,
        inkDisabled: 0xA39C8C,
        honey: 0xF2B544,
        honeyEdge: 0xB07A12,
        honeyInk: 0x8A5A00,
        honeySoft: 0xFBEBC8,
        honeyWash: 0xFDF5E2,
        honeyLine: 0xE3C98A,
        onHoney: 0x1A1407,
        onAccount: 0x0E0F12,
        focusRing: 0x8A5A00,
        statusRunning: 0x1B6E46,
        statusRunningSoft: 0xDCEFE3,
        statusWaiting: 0x8A5A00,
        statusWaitingSoft: 0xFBEBC8,
        statusDone: 0x2F5FB8,
        statusDoneSoft: 0xE0E9F8,
        statusFailed: 0xB3261E,
        statusFailedSoft: 0xF7DEDB,
        statusIdle: 0x5F5A50,
        statusIdleSoft: 0xE9E5DB,
        termGutter: 0xA39C8C,
        diffAddInk: 0x1B5E3D,
        diffAddBg: 0xE3F2E8,
        diffDelInk: 0x8F1F18,
        diffDelBg: 0xF8E3E0,
        purposes: [
            .code: 0x2F62C2,
            .review: 0x7A4BC4,
            .test: 0x1F7A4F,
            .debug: 0xB83A30,
            .docs: 0x7A6512,
            .deploy: 0x137487,
            .refactor: 0xA35A12,
            .research: 0x56606E,
            .shell: 0x5F5A50,
        ],
        accounts: [
            Account(token: "account.teal", hex: 0x2E9C8C),
            Account(token: "account.pink", hex: 0xC9578A),
            Account(token: "account.violet", hex: 0x8C79E2),
            Account(token: "account.lime", hex: 0x7F9420),
            Account(token: "account.sky", hex: 0x2F8BC4),
            Account(token: "account.apricot", hex: 0xC8702A),
            Account(token: "account.sand", hex: 0xA08436),
            Account(token: "account.sage", hex: 0x5B9462),
        ])
}
