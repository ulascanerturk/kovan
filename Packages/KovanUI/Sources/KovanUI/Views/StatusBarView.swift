import KovanCore
import SwiftUI

/// The 28-point status bar: global counts on the left, the active session's account, model and shell on the right.
public struct StatusBarView: View {
    @Environment(AppModel.self) private var model

    /// Creates the status bar.
    public init() {}

    /// The view hierarchy.
    public var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                StatusGlyph(shape: .running, size: 12, pulses: model.sessions.runningCount > 0)
                Text(verbatim: Strings.format("statusbar.running", model.sessions.runningCount))
            }
            HStack(spacing: 6) {
                StatusGlyph(shape: .waiting, size: 12)
                Text(verbatim: Strings.format("statusbar.waiting", model.sessions.waitingCount))
            }
            Spacer(minLength: 0)
            if let active = model.sessions.activeSession {
                if let summary = accountSummary(active) {
                    Text(verbatim: summary).lineLimit(1)
                }
                if model.accounts.account(active.meta.accountID)?.isLocal == true {
                    // A local server has no account limits: the gauge's place says so (ADR-0022).
                    Text(kv: "usage.local").kovanText(.monoSmall)
                } else if let id = active.meta.accountID,
                    let usage = UsagePresentation.compact(for: model.accounts.usage[id])
                {
                    StatusBarUsage(gauge: usage, account: model.accounts.account(id))
                }
                Text(verbatim: "\(shellName(active)) · UTF-8").kovanText(.monoSmall)
            }
        }
        .kovanText(.caption)
        .foregroundStyle(KovanColor.inkSecondary)
        .padding(.horizontal, 14)
        .frame(height: KovanMetrics.statusBarHeight)
        .background(KovanColor.surfaceChrome)
        .overlay(alignment: .top) { KovanColor.line.frame(height: 1) }
    }

    private func accountSummary(_ session: SessionRuntime) -> String? {
        let parts = [model.accounts.account(session.meta.accountID)?.displayName, session.meta.modelDisplayName]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func shellName(_ session: SessionRuntime) -> String {
        session.foregroundProcess?.name ?? session.meta.launchCommand?.first ?? "zsh"
    }
}

/// The most-used limit of the active session's account: a short bar and "%58 · 5 sa".
private struct StatusBarUsage: View {
    let gauge: UsageGauge
    let account: AccountProfile?

    var body: some View {
        HStack(spacing: 6) {
            UsageBarView(
                fraction: gauge.fraction, color: gauge.level.color(normal: KovanColor.account(account?.colorToken))
            )
            .frame(width: 32)
            Text(verbatim: "\(gauge.percentText) · \(gauge.kindLabel)").kovanText(.monoSmall)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: gauge.summary))
    }
}
