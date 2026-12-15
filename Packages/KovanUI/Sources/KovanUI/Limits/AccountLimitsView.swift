import KovanCore
import SwiftUI

/// "Tüm hesap limitleri": every account with plan limits, one below the other, each with all the limits
/// its CLI reported — the session limit, the weekly ones — as bars (design §14.4).
///
/// Presented by `App/` as an overlay of the main window, like the palette and the account screens.
public struct AccountLimitsView: View {
    let model: AccountLimitsModel

    /// Creates the view.
    public init(model: AccountLimitsModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        let entries = model.entries
        OverlayPanel(
            width: 560, labelKey: "limits.window.title", onDismiss: { model.dismiss() },
            content: {
                OverlayHeader(icon: .clock, titleKey: "limits.window.title") { EmptyView() }
                if entries.isEmpty {
                    Text(kv: "limits.window.none")
                        .font(KovanFont.interface(12.5))
                        .foregroundStyle(KovanColor.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(KovanSpace.s4)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(entries) { entry in
                                AccountLimitsCard(entry: entry, isLast: entry.id == entries.last?.id)
                            }
                        }
                    }
                    .frame(height: min(Self.height(of: entries), 520))
                }
                OverlayFooter {
                    Text(kv: "inspector.limits.hint").lineLimit(2)
                    Spacer(minLength: 0)
                    Button {
                        model.dismiss()
                    } label: {
                        Text(kv: "diagnostics.close")
                    }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                }
            }
        )
    }

    /// The height the list needs, so a short list does not leave an empty panel and a long one scrolls.
    static func height(of entries: [AccountLimitsModel.Entry]) -> CGFloat {
        entries.reduce(0) { total, entry in
            let rows = UsagePresentation.gauges(for: entry.usage, agent: entry.account.agent)
            let body = rows.isEmpty ? 34 : rows.reduce(0) { $0 + ($1.resetText == nil ? 30 : 46) }
            return total + 56 + CGFloat(body) + CGFloat(max(rows.count - 1, 0)) * 10
        }
    }
}

/// One account of the window: who it is, when it last reported, and its limits.
private struct AccountLimitsCard: View {
    let entry: AccountLimitsModel.Entry
    let isLast: Bool

    var body: some View {
        let account = entry.account
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: KovanSpace.s3) {
                AccountBadge(letter: account.badgeLetter, color: KovanColor.account(account.colorToken), size: 18)
                Text(verbatim: account.displayName)
                    .font(KovanFont.interface(13, .semibold))
                    .foregroundStyle(KovanColor.inkStrong)
                    .lineLimit(1)
                Text(
                    verbatim: [account.agent.productName, account.planLabel].compactMap { $0 }.joined(separator: " · ")
                )
                .font(KovanFont.interface(11.5))
                .foregroundStyle(KovanColor.inkMuted)
                .lineLimit(1)
                Spacer(minLength: 8)
                if let reported = UsagePresentation.reportedText(for: entry.usage) {
                    Text(verbatim: reported)
                        .font(KovanFont.interface(11))
                        .foregroundStyle(KovanColor.inkMuted)
                }
            }
            AccountLimitsList(account: account, usage: entry.usage)
        }
        .padding(.horizontal, KovanSpace.s4)
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            if !isLast { KovanColor.lineSubtle.frame(height: 1) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: account.displayName))
    }
}
