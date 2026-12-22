import KovanCore
import SwiftUI

/// One result row of the palette: icon or letter tile, title and subtitle, account badge and model,
/// status dot and shortcut (command-palette mockup).
struct PaletteRowView: View {
    let row: PaletteRow
    let isSelected: Bool
    let onRun: () -> Void
    let onHover: () -> Void

    var body: some View {
        let item = row.item
        Button(action: onRun) {
            HStack(spacing: 12) {
                tile(item)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    highlighted(item.title, row.titleRanges, base: KovanColor.inkStrong)
                        .font(KovanFont.interface(13.5, .medium))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if let subtitle = item.subtitle {
                        highlighted(subtitle, row.subtitleRanges, base: KovanColor.inkSecondary)
                            .font(KovanFont.interface(12))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing(item)
                Group {
                    if let shortcut = item.shortcut, !shortcut.isEmpty { Kbd(text: shortcut) }
                }
                .frame(minWidth: 64, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .frame(height: item.section.rowHeight)
            .background(
                isSelected ? KovanColor.surfaceSelected : .clear, in: RoundedRectangle(cornerRadius: KovanRadius.md)
            )
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.md)
                    .strokeBorder(isSelected ? KovanColor.lineSelected : .clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: KovanRadius.md))
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .onHover { if $0 { onHover() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityValue(item.shortcut ?? "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onRun() }
    }

    @ViewBuilder
    private func tile(_ item: PaletteItem) -> some View {
        if let badge = item.tileBadge {
            AccountBadge(letter: badge.letter, color: badge.color, size: 28)
        } else if let icon = item.icon {
            IconView(icon)
                .foregroundStyle(item.iconTint)
                .frame(width: 28, height: 28)
                .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        }
    }

    private func trailing(_ item: PaletteItem) -> some View {
        HStack(spacing: 6) {
            if let status = item.status {
                StatusGlyph(status, size: 12)
                    .padding(.trailing, 2)
            }
            if let badge = item.badge {
                AccountBadge(letter: badge.letter, color: badge.color, size: 16)
            }
            if let detail = item.detail {
                Text(verbatim: detail)
                    .kovanText(.small)
                    .foregroundStyle(KovanColor.inkSecondary)
                    .lineLimit(1)
            }
        }
    }

    /// The text with the matched characters underlined and in the strongest ink (honey is kept for the
    /// primary action and for waiting states).
    private func highlighted(_ text: String, _ ranges: [Range<Int>], base: Color) -> Text {
        var attributed = AttributedString(text)
        attributed.foregroundColor = base
        let characters = attributed.characters
        let spans = ranges.compactMap { range -> Range<AttributedString.Index>? in
            guard range.upperBound <= characters.count else { return nil }
            let start = characters.index(characters.startIndex, offsetBy: range.lowerBound)
            let end = characters.index(characters.startIndex, offsetBy: range.upperBound)
            return start..<end
        }
        for span in spans {
            attributed[span].foregroundColor = KovanColor.inkStrong
            attributed[span].underlineStyle = .single
        }
        return Text(attributed)
    }
}
