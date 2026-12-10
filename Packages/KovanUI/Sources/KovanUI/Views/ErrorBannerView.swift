import SwiftUI

/// Shows ``AppModel/lastError`` at the top of the content area until the user dismisses it.
struct ErrorBannerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let message = model.lastError {
            HStack(alignment: .top, spacing: 10) {
                StatusGlyph(shape: .failed, size: 12).padding(.top, 3)
                Text(verbatim: message)
                    .font(KovanFont.interface(12.5))
                    .foregroundStyle(KovanColor.ink)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    model.lastError = nil
                } label: {
                    IconView(.close)
                }
                .buttonStyle(KovanIconButtonStyle(kind: .ghost, size: .sm))
                .accessibilityLabel(Text(kv: "error.banner.dismiss"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(KovanColor.surfaceOverlay, in: RoundedRectangle(cornerRadius: KovanRadius.lg))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.lg).strokeBorder(KovanColor.lineStrong) }
            .kovanOverlayShadow()
            .frame(maxWidth: 560)
            .padding(.top, 12)
            .accessibilityElement(children: .combine)
        }
    }
}
