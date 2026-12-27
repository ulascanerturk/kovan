import KovanCore
import SwiftUI

/// The inspector, in two tabs: "Oturum" — details of the active session, its context window and,
/// filling the rest of the panel, the side assistant (there even without a session) — and "Gezgin", the
/// file explorer of the terminal's working directory.
public struct InspectorView: View {
    @Environment(AppModel.self) private var model

    /// Creates the inspector.
    public init() {}

    /// The view hierarchy.
    public var body: some View {
        VStack(spacing: 0) {
            InspectorTabBar()
            let session = model.sessions.activeSession
            switch model.inspectorTab {
            case .session:
                if let session {
                    SessionSection(session: session)
                    ContextSection(session: session)
                    // An agent's account, unless it is a local server, which has no limits (ADR-0022).
                    if session.meta.agent != .none, let account = model.accounts.account(session.meta.accountID),
                        !account.isLocal
                    {
                        LimitsSection(account: account)
                    }
                }
                // The assistant is the window's, not the session's: it stays as tabs and groups change.
                AssistantPanelView()
            case .explorer:
                if let session {
                    ExplorerView(session: session)
                        .id(session.id)
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
        .font(KovanFont.interface(12.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(KovanColor.surfaceChrome)
    }
}

/// The tabs at the top of the inspector: the label of the chosen one in strong ink over a honey line.
private struct InspectorTabBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: KovanSpace.s1) {
            tab(.session, icon: .inspector, key: "inspector.tab.session")
            tab(.explorer, icon: .folder, key: "inspector.tab.explorer")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, KovanSpace.s3)
        .frame(height: 40)
        .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1) }
        .accessibilityElement(children: .contain)
    }

    private func tab(_ tab: InspectorTab, icon: KovanIcon, key: String) -> some View {
        InspectorTabButton(isSelected: model.inspectorTab == tab, icon: icon, key: key) {
            model.inspectorTab = tab
        }
    }
}

private struct InspectorTabButton: View {
    let isSelected: Bool
    let icon: KovanIcon
    let key: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                IconView(icon, size: 14)
                Text(kv: key).kovanText(isSelected ? .bodyStrong : .body)
            }
            .foregroundStyle(isSelected ? KovanColor.inkStrong : (hovering ? KovanColor.ink : KovanColor.inkMuted))
            .padding(.horizontal, KovanSpace.s2)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                (isSelected ? KovanColor.honeyInk : .clear).frame(height: 2)
            }
            .contentShape(Rectangle())
            .kovanFocusRing(radius: KovanRadius.sm, isInside: true)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .kovanPointerCursor()
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct InspectorSection<Content: View>: View {
    var spacing: CGFloat = 10
    var showsSeparator = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, KovanSpace.s4)
            .padding(.vertical, KovanSpace.s4)
            .overlay(alignment: .bottom) {
                if showsSeparator { KovanColor.lineSubtle.frame(height: 1) }
            }
    }
}

private struct SessionSection: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        let account = model.accounts.account(session.meta.accountID)
        InspectorSection(spacing: 12) {
            SectionLabel(key: "inspector.session.title")
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 9) {
                row("inspector.session.model") {
                    Text(verbatim: session.meta.modelDisplayName ?? "—")
                        .kovanText(.bodyStrong)
                        .foregroundStyle(KovanColor.ink)
                }
                row("inspector.session.provider") {
                    Text(verbatim: account.map { providerName($0.provider) } ?? "—")
                }
                row("inspector.session.account") {
                    HStack(spacing: 6) {
                        AccountBadge(account)
                        Text(verbatim: accountLine(account)).lineLimit(1)
                    }
                }
                // A remote machine's tab says where it connects (design §15.17).
                if let host = model.sessions.remoteHost(of: session.id) {
                    row("inspector.session.machine") {
                        Text(verbatim: host.address)
                            .kovanText(.monoSmall)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                row("inspector.session.directory") {
                    Text(verbatim: session.meta.workingDirectory.abbreviatedPath)
                        .kovanText(.monoSmall)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                row("inspector.session.branch") {
                    Text(verbatim: session.meta.gitBranch ?? "—")
                        .kovanText(.monoSmall)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(KovanColor.ink)
        }
    }

    private func row(_ key: String, @ViewBuilder value: () -> some View) -> some View {
        GridRow {
            Text(kv: key)
                .foregroundStyle(KovanColor.inkMuted)
                .frame(width: 72, alignment: .leading)
            value().frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
        }
    }

    private func accountLine(_ account: AccountProfile?) -> String {
        guard let account else { return Strings.text("session.noAccount") }
        return [account.displayName, account.planLabel].compactMap { $0 }.joined(separator: " · ")
    }

    private func providerName(_ provider: ProviderKind) -> String { provider.displayName }
}

/// The limits of the active session's account, between the context window and the assistant: the
/// session limit and the weekly ones, as the account's CLI reported them (design §14.4).
private struct LimitsSection: View {
    @Environment(AppModel.self) private var model
    let account: AccountProfile

    var body: some View {
        let usage = model.accounts.usage[account.id]
        InspectorSection {
            HStack {
                SectionLabel(key: "inspector.limits.title")
                Spacer()
                if let reported = UsagePresentation.reportedText(for: usage) {
                    Text(verbatim: reported)
                        .font(KovanFont.interface(11))
                        .foregroundStyle(KovanColor.inkMuted)
                }
            }
            AccountLimitsList(
                account: account, usage: usage, isAsking: model.usageAsking.contains(account.id))
        }
    }
}

private struct ContextSection: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        let gauge = UsagePresentation.context(session.meta.context)
        InspectorSection {
            HStack {
                SectionLabel(key: "inspector.context.title")
                Spacer()
                if session.meta.agent != .none {
                    Text(verbatim: gauge.label)
                        .font(gauge.hasData ? KovanTextStyle.monoSmall.font : KovanTextStyle.caption.font)
                        .foregroundStyle(gauge.hasData ? KovanColor.inkSecondary : KovanColor.inkMuted)
                }
            }
            if session.meta.agent == .none {
                hint("inspector.context.none")
            } else {
                let account = model.accounts.account(session.meta.accountID)
                UsageBarView(
                    fraction: gauge.fraction,
                    color: gauge.level.color(normal: KovanColor.account(account?.colorToken)), height: 6)
                if let cost = gauge.costText {
                    HStack {
                        Text(kv: "inspector.context.cost").foregroundStyle(KovanColor.inkMuted)
                        Spacer()
                        Text(verbatim: cost).kovanText(.monoSmall).foregroundStyle(KovanColor.inkSecondary)
                    }
                    .font(KovanFont.interface(11.5))
                }
                hint("inspector.context.hint")
            }
        }
    }

    private func hint(_ key: String) -> some View {
        Text(kv: key)
            .font(KovanFont.interface(11.5))
            .lineSpacing(2)
            .foregroundStyle(KovanColor.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
