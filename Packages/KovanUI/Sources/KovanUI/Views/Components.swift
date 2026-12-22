import KovanCore
import SwiftUI

// Components of the design system (`Design/design-system/components/bundle.css`), drawn natively.

/// The one-letter, coloured badge that identifies an account. The design sizes are 14, 16, 18 and 28 pt;
/// other sizes (the account screens) scale the letter and the radius proportionally.
struct AccountBadge: View {
    let letter: String
    let color: Color
    var size: CGFloat = KovanSize.badge

    var body: some View {
        let metrics = Self.metrics(for: size)
        Text(verbatim: letter)
            .font(KovanFont.interface(metrics.font, .bold))
            .foregroundStyle(KovanColor.onAccount)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: metrics.radius))
            .accessibilityHidden(true)
    }

    /// The letter size and corner radius of a badge side.
    static func metrics(for size: CGFloat) -> (font: CGFloat, radius: CGFloat) {
        switch size {
        case 14: (9, KovanRadius.xs)
        case 16: (9.5, KovanRadius.xs)
        case 18: (10, 5)
        case 28: (13, 7)
        default: (size * 0.46, size / 4)
        }
    }
}

extension AccountBadge {
    /// The badge of a profile, or the neutral shell badge when there is none.
    init(_ account: AccountProfile?, size: CGFloat = KovanSize.badge) {
        self.init(
            letter: account?.badgeLetter ?? "$",
            color: KovanColor.account(account?.colorToken),
            size: size
        )
    }
}

/// What a collapsed or expanded group header shows for the strongest mark inside it: the status shape
/// of the mark (a hexagon for approval and input), with the number of approvals when more than one waits.
struct GroupAttentionMark: View {
    let mark: AttentionMark
    let approvalCount: Int

    var body: some View {
        HStack(spacing: 4) {
            StatusGlyph(shape: mark.shape, size: 11)
            if mark == .awaitingApproval, approvalCount > 1 {
                Text(verbatim: "\(approvalCount)")
                    .font(KovanFont.interface(10.5, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(mark.color)
            }
        }
        .help(Text(kv: mark.labelKey))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            mark == .awaitingApproval && approvalCount > 1
                ? Text(verbatim: Strings.format("attention.groupApprovals", approvalCount))
                : Text(kv: mark.labelKey))
    }
}

/// An upper-case section label of the sidebar and the inspector (the `overline` style).
struct SectionLabel: View {
    let key: String

    var body: some View {
        Text(kv: key)
            .kovanText(.overline)
            .foregroundStyle(KovanColor.inkMuted)
    }
}

/// The rounded status label next to the title: status shape and word on the `-soft` background.
struct StatusPill: View {
    let status: SessionStatus

    var body: some View {
        HStack(spacing: 6) {
            StatusGlyph(status, size: 12)
            Text(kv: status.labelKey).font(KovanFont.interface(11, .medium)).lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, KovanSpace.s2)
        .frame(height: 20)
        .foregroundStyle(KovanColor.status(status))
        .background(KovanColor.statusSoft(status), in: Capsule())
    }
}

/// A keyboard shortcut chip (`Kbd`): glyphs such as `⌘K` or `esc` on `surface-tile`.
struct Kbd: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .kovanText(.kbd)
            .foregroundStyle(KovanColor.inkSecondary)
            .padding(.horizontal, KovanSpace.s1)
            .frame(height: 18)
            .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.xs))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.xs).strokeBorder(KovanColor.lineStrong) }
            .accessibilityHidden(true)
    }
}

/// The shortcut inside a button label (`.kv-btn__kbd`): mono 11/500 at 75 % of the label colour.
struct ButtonKbd: View {
    let text: String

    var body: some View {
        Text(verbatim: text).kovanText(.kbd).opacity(0.75).accessibilityHidden(true)
    }
}

/// The 2 pt keyboard focus ring, 2 pt outside the control.
private struct FocusRing: ViewModifier {
    let radius: CGFloat
    let isInside: Bool
    @Environment(\.isFocused) private var isFocused

    func body(content: Content) -> some View {
        content.overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: isInside ? radius : radius + 3)
                    .strokeBorder(KovanColor.focusRing, lineWidth: 2)
                    .padding(isInside ? 0 : -5)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    /// Draws the design system's focus ring (2 pt `focus-ring`, 2 pt offset) while this control has
    /// keyboard focus. `isInside` draws it within the control's edge, for a control whose surroundings clip
    /// what lies outside it (tabs, full-width rows).
    func kovanFocusRing(radius: CGFloat = KovanRadius.md, isInside: Bool = false) -> some View {
        modifier(FocusRing(radius: radius, isInside: isInside))
    }

    /// The focus ring for a control whose focus the caller tracks itself (a `@FocusState`).
    func kovanFocusRing(_ isFocused: Bool, radius: CGFloat = KovanRadius.md) -> some View {
        overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: radius + 3)
                    .strokeBorder(KovanColor.focusRing, lineWidth: 2)
                    .padding(-5)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The text buttons of the design system: `primary` (honey, one per view), `secondary` and `ghost`.
struct KovanButtonStyle: ButtonStyle {
    /// The three kinds.
    enum Kind {
        /// Honey fill: the one action the view exists for.
        case primary
        /// Raised surface with a strong border.
        case secondary
        /// No fill, no border; for dense chrome.
        case ghost
    }

    /// The two sizes: `sm` 32 pt (inside cards and rows), `md` 36 pt.
    enum Size {
        case sm, md

        var height: CGFloat { self == .sm ? KovanSize.control : KovanSize.controlLg }
        var font: Font { KovanFont.interface(self == .sm ? 12.5 : 13, .medium) }
    }

    var kind: Kind = .secondary
    var size: Size = .md
    /// A secondary button on the approval card's honey wash: transparent with the wash's border.
    var onWash = false

    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, style: self)
    }

    private struct StyledLabel: View {
        let configuration: ButtonStyleConfiguration
        let style: KovanButtonStyle
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: KovanRadius.md)
            configuration.label
                .font(
                    style.kind == .primary
                        ? KovanFont.interface(style.size == .sm ? 12.5 : 13, .semibold) : style.size.font
                )
                .foregroundStyle(foreground)
                .padding(.horizontal, KovanSpace.s3)
                .frame(height: style.size.height)
                .background(background, in: shape)
                .overlay { shape.strokeBorder(border) }
                .brightness(style.kind == .primary && (hovering || configuration.isPressed) ? 0.06 : 0)
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { hovering = $0 }
                .kovanPointerCursor()
                .kovanFocusRing()
        }

        private var hot: Bool { hovering || configuration.isPressed }

        private var foreground: Color {
            switch style.kind {
            case .primary: KovanColor.onHoney
            case .secondary: KovanColor.ink
            case .ghost: hot ? KovanColor.ink : KovanColor.inkSecondary
            }
        }

        private var background: Color {
            switch style.kind {
            case .primary: KovanColor.honey
            case .secondary:
                style.onWash
                    ? (hot ? KovanColor.surfaceHover : .clear)
                    : (hot ? KovanColor.surfaceHover : KovanColor.surfaceRaised)
            case .ghost: .clear
            }
        }

        private var border: Color {
            switch style.kind {
            case .primary: KovanColor.honeyEdge
            case .secondary: style.onWash ? KovanColor.honeyLine : KovanColor.lineStrong
            case .ghost: .clear
            }
        }
    }
}

/// The square icon-only buttons of the design system. Pair with an accessibility label.
struct KovanIconButtonStyle: ButtonStyle {
    /// The three kinds; `primary` is only the composer's send button.
    enum Kind {
        case ghost, secondary, primary
    }

    /// 28 pt (radius 6), 32 pt or 36 pt (the pane header's pickers); the larger ones have radius 8.
    enum Size {
        case sm, md, lg

        var side: CGFloat {
            switch self {
            case .sm: KovanSize.controlSm
            case .md: KovanSize.control
            case .lg: KovanSize.controlLg
            }
        }

        var radius: CGFloat { self == .sm ? KovanRadius.sm : KovanRadius.md }
    }

    var kind: Kind = .ghost
    var size: Size = .md
    /// A toggle that is on (a panel that is shown): the selected surface and full ink, like a hovered
    /// button at rest. Only for `ghost`.
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, style: self)
    }

    private struct StyledLabel: View {
        let configuration: ButtonStyleConfiguration
        let style: KovanIconButtonStyle
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let side = style.size.side
            let shape = RoundedRectangle(cornerRadius: style.size.radius)
            let hot = hovering || configuration.isPressed
            configuration.label
                .foregroundStyle(
                    style.kind == .primary
                        ? KovanColor.onHoney : (hot || style.isOn ? KovanColor.ink : KovanColor.inkSecondary)
                )
                .frame(width: side, height: side)
                .background(
                    style.kind == .primary ? KovanColor.honey : (hot ? KovanColor.surfaceHover : restFill), in: shape
                )
                .overlay {
                    shape.strokeBorder(
                        style.kind == .primary
                            ? KovanColor.honeyEdge : (style.kind == .ghost ? .clear : KovanColor.lineStrong))
                }
                .brightness(style.kind == .primary && hot ? 0.06 : 0)
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { hovering = $0 }
                .kovanPointerCursor()
                .kovanFocusRing(radius: style.size.radius)
        }

        private var restFill: Color {
            style.isOn && style.kind == .ghost ? KovanColor.surfaceSelected : .clear
        }
    }
}

/// The on-off chip that filters the sidebar to one account: a pill with an optional 18 pt badge.
struct FilterChip: View {
    let label: String
    let account: AccountProfile?
    let isOn: Bool
    /// A session of the chip's account — or, on "All", a session the filter hides — waits for the user.
    var waiting: AttentionMark?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let account {
                    AccountBadge(
                        letter: account.badgeLetter, color: KovanColor.account(account.colorToken), size: 18
                    )
                    .clipShape(Circle())
                }
                Text(verbatim: label).font(KovanFont.interface(12, .medium))
                if let waiting {
                    StatusGlyph(shape: waiting.shape, size: 10)
                        .accessibilityLabel(Text(kv: waiting.labelKey))
                        .accessibilityHidden(false)
                }
            }
            .padding(.leading, account == nil ? 10 : KovanSpace.s1)
            .padding(.trailing, 10)
            .frame(height: KovanSize.controlSm)
            .foregroundStyle(isOn ? KovanColor.inkStrong : KovanColor.inkSecondary)
            .background(isOn ? KovanColor.surfaceSelected : .clear, in: Capsule())
            .overlay { Capsule().strokeBorder(isOn || hovering ? KovanColor.lineSelected : KovanColor.lineStrong) }
            .contentShape(Capsule())
            .kovanFocusRing(radius: KovanSize.controlSm / 2)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .kovanPointerCursor()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension View {
    /// The look of a picker button (`PickerButton`): 36 pt, raised, strong border, 12.5 pt text.
    func pickerButtonStyle() -> some View {
        padding(.horizontal, 10)
            .frame(height: KovanSize.controlLg)
            .font(KovanFont.interface(12.5))
            .foregroundStyle(KovanColor.ink)
            .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.lineStrong) }
            .kovanFocusRing()
    }

    /// The look of a text input: raised surface, `line-control` border, 8 pt radius.
    func fieldStyle(height: CGFloat = KovanSize.control, radius: CGFloat = KovanRadius.md) -> some View {
        frame(height: height)
            .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(KovanColor.lineControl) }
    }
}

extension SessionStatus {
    /// String Catalog key of the status label.
    var labelKey: String {
        switch self {
        case .starting: "status.starting"
        case .idle: "status.idle"
        case .running: "status.running"
        case .awaitingApproval: "status.awaitingApproval"
        case .awaitingInput: "status.awaitingInput"
        case .completed: "status.completed"
        case .failed: "status.failed"
        case .exited: "status.exited"
        }
    }
}

extension Purpose {
    /// String Catalog key of the purpose label.
    var labelKey: String { "purpose.\(rawValue)" }
}

extension URL {
    /// The path with the home directory shortened to `~`.
    var abbreviatedPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}

extension SessionMeta {
    /// The model name without its family prefix ("Claude Opus 5.5" → "Opus 5.5"), for narrow places.
    var shortModelName: String? {
        guard let name = modelDisplayName else { return nil }
        for prefix in ["Claude ", "Gemini CLI "] where name.hasPrefix(prefix) {
            return String(name.dropFirst(prefix.count))
        }
        return name
    }
}
