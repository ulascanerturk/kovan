import KovanCore
import SwiftUI

/// The limits of one account, one row each: name and share, a bar, and when the window starts over.
///
/// Used by the inspector and by the window of all accounts, so a limit reads the same in both. Shows only
/// what the account's CLI reported (design §14.4); an account without a report says so.
struct AccountLimitsList: View {
    let account: AccountProfile
    let usage: AccountUsage?
    /// Whether the account's CLI is being asked for its limits now.
    let isAsking: Bool

    var body: some View {
        let gauges = UsagePresentation.gauges(for: usage, agent: account.agent)
        VStack(alignment: .leading, spacing: 10) {
            if gauges.isEmpty {
                Text(kv: isAsking ? "inspector.limits.asking" : "inspector.limits.empty")
                    .font(KovanFont.interface(11.5))
                    .lineSpacing(2)
                    .foregroundStyle(KovanColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(gauges) { gauge in
                    LimitRow(gauge: gauge, color: KovanColor.account(account.colorToken))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One limit: "Haftalık · tüm modeller … %41", the bar, "sıfırlanma Cmt 09:00".
private struct LimitRow: View {
    let gauge: UsageGauge
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: gauge.title)
                    .font(KovanFont.interface(12))
                    .foregroundStyle(KovanColor.ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: gauge.percentText)
                    .kovanText(.monoSmall)
                    .foregroundStyle(KovanColor.inkSecondary)
            }
            UsageBarView(fraction: gauge.fraction, color: gauge.level.color(normal: color), height: 6)
            if let reset = gauge.resetText {
                Text(verbatim: reset)
                    .font(KovanFont.interface(11))
                    .foregroundStyle(KovanColor.inkMuted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: gauge.spoken))
        .accessibilityValue(Text(verbatim: gauge.percentText))
    }
}
