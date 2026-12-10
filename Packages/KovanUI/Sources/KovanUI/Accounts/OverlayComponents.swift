import KovanCore
import SwiftUI

/// The shared frame of the overlay screens: the dimmed backdrop and a centred panel in the palette's
/// visual language. Clicking the backdrop calls `onDismiss`.
struct OverlayPanel<Content: View>: View {
    let width: CGFloat
    let labelKey: String
    let onDismiss: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .top) {
            KovanColor.scrim
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)
            VStack(spacing: 0) { content }
                .frame(width: width)
                .background(KovanColor.surfaceOverlay)
                .clipShape(RoundedRectangle(cornerRadius: KovanMetrics.paletteRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: KovanMetrics.paletteRadius).strokeBorder(KovanColor.lineStrong)
                }
                .kovanOverlayShadow()
                .padding(.top, KovanMetrics.paletteTopInset)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(kv: labelKey))
                .accessibilityAddTraits(.isModal)
        }
        .ignoresSafeArea()
    }
}

/// The title row of an overlay panel: icon, title, optional trailing content and the `esc` key cap.
struct OverlayHeader<Trailing: View>: View {
    let icon: KovanIcon
    let titleKey: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: KovanSpace.s3) {
            IconView(icon).foregroundStyle(KovanColor.inkSecondary)
            Text(kv: titleKey)
                .kovanText(.title)
                .foregroundStyle(KovanColor.inkStrong)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
            Kbd(text: "esc")
        }
        .padding(.horizontal, KovanSpace.s4)
        .frame(height: 52)
        .overlay(alignment: .bottom) { KovanColor.line.frame(height: 1) }
    }
}

/// The footer bar of an overlay panel.
struct OverlayFooter<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: KovanSpace.s3) { content }
            .kovanText(.caption)
            .foregroundStyle(KovanColor.inkSecondary)
            .padding(.horizontal, KovanSpace.s4)
            .frame(height: 52)
            .background(KovanColor.surfaceChrome)
            .overlay(alignment: .top) { KovanColor.line.frame(height: 1) }
    }
}

/// An upper-case label above a field (the `overline` style); brighter while the field has the keyboard.
struct FieldLabel: View {
    let key: String
    var isFocused = false

    var body: some View {
        Text(kv: key)
            .kovanText(.overline)
            .foregroundStyle(isFocused ? KovanColor.inkStrong : KovanColor.inkMuted)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The coloured square with an account's letter (the palette's account tile).
struct BadgeTile: View {
    let account: AccountProfile?
    var letter: String?
    var colorToken: String?
    var size: CGFloat = 28

    var body: some View {
        AccountBadge(
            letter: letter ?? account?.badgeLetter ?? "",
            color: KovanColor.account(colorToken ?? account?.colorToken),
            size: size)
    }
}

/// The name of a model without its family prefix, for chips ("Claude Opus 5.5" → "Opus 5.5").
func shortModelName(_ display: String) -> String {
    for prefix in ["Claude ", "Gemini CLI ", "Gemini "] where display.hasPrefix(prefix) {
        return String(display.dropFirst(prefix.count))
    }
    return display
}
