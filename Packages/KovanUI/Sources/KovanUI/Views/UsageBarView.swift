import SwiftUI

extension UsageLevel {
    /// The bar colour: the account's own colour while normal, then honey, then the failure colour.
    func color(normal: Color) -> Color {
        switch self {
        case .normal: normal
        case .warning: KovanColor.honeyInk
        case .critical: KovanColor.statusFailed
        }
    }
}

/// The 6 pt meter bar of the design system: a rounded fill on the `line` track.
struct UsageBarView: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: proxy.size.width * min(max(fraction, 0), 1))
        }
        .frame(height: height)
        .background(KovanColor.line, in: RoundedRectangle(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}
