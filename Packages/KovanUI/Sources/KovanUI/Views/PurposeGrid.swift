import KovanCore
import SwiftUI

/// The nine purposes as a grid of icon tiles; the selected one is highlighted.
struct PurposeGrid: View {
    /// The highlighted purpose, or nil for none.
    let selection: Purpose?
    /// Whether the highlighted purpose is only what the classifier chose (drawn softer).
    var isAutomatic = false
    let onSelect: (Purpose) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Purpose.allCases, id: \.self) { purpose in
                let isOn = selection == purpose
                Button {
                    onSelect(purpose)
                } label: {
                    VStack(spacing: 5) {
                        IconView(KovanIcon(purpose), size: 18).foregroundStyle(KovanColor.purpose(purpose))
                        Text(kv: purpose.labelKey).kovanText(.caption).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .foregroundStyle(isOn ? KovanColor.inkStrong : KovanColor.inkSecondary)
                    .background(
                        isOn ? KovanColor.surfaceSelected.opacity(isAutomatic ? 0.5 : 1) : .clear,
                        in: RoundedRectangle(cornerRadius: KovanRadius.md)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: KovanRadius.md)
                            .strokeBorder(isOn && !isAutomatic ? KovanColor.lineSelected : KovanColor.line)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: KovanRadius.md))
                    .kovanFocusRing()
                }
                .buttonStyle(.plain)
                .kovanPointerCursor()
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}
