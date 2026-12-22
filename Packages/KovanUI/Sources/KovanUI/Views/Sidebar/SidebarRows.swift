import KovanCore
import Observation
import SwiftUI

/// The interaction state the outline shares with the SwiftUI rows hosted in its cells.
@MainActor
@Observable
final class SidebarUIState {
    /// The row whose title is being edited in place.
    var renaming: SidebarItem?
    /// The group header the outline's selection rests on (a click or the arrow keys put it there).
    var selectedGroup: GroupID?
    /// Called when an in-place edit ends: the new title, or nil when it was cancelled.
    @ObservationIgnored var onFinishRename: ((SidebarItem, String?) -> Void)?
}

/// The one-line title field that replaces a title while it is renamed.
private struct InlineRenameField: View {
    let initial: String
    let font: Font
    let onFinish: (String?) -> Void

    @State private var text = ""
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(KovanColor.ink)
            .focused($focused)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.xs))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.xs).strokeBorder(KovanColor.lineControl) }
            .onAppear {
                text = initial
                focused = true
            }
            .onSubmit { finish(text) }
            .onExitCommand { finish(nil) }
            .onChange(of: focused) { _, isFocused in
                // Clicking elsewhere keeps what was typed.
                if !isFocused { finish(text) }
            }
    }

    private func finish(_ result: String?) {
        guard !finished else { return }
        finished = true
        onFinish(result)
    }
}

/// A group header of the outline: disclosure arrow, folder, name, the strongest attention mark, the
/// running pulse and the number of sessions shown.
struct SidebarGroupRow: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarUIState.self) private var ui
    let groupID: GroupID
    let isFirst: Bool
    @State private var hovering = false

    var body: some View {
        if let group = model.workspace.group(groupID) {
            let shown = model.visibleSessions(in: group.id)
            let all = model.sessions.sessions(in: group.id)
            let attention = GroupAttention(all)
            let status = model.autopilotGroupStatus(group.id)
            HStack(spacing: KovanSpace.s2) {
                IconView(.chevronRight, size: 12, lineWidth: IconView.arrowLineWidth)
                    .foregroundStyle(KovanColor.inkMuted)
                    .rotationEffect(.degrees(group.isCollapsed ? 0 : 90))
                    .animation(.easeOut(duration: 0.15), value: group.isCollapsed)
                IconView(.folder).foregroundStyle(KovanColor.inkSecondary)
                title(group)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if group.autopilotRules.ruleSet == .unrestricted {
                    // The one rule set that lets the model decide alone: marked, quietly, in the warning ink.
                    IconView(.shieldAlert, size: 11)
                        .foregroundStyle(KovanColor.honeyInk)
                }
                if let status {
                    AutopilotGroupMark(status: status)
                }
                if let mark = attention.mark {
                    GroupAttentionMark(mark: mark, approvalCount: attention.approvalCount)
                }
                if all.contains(where: { $0.status == .running }) {
                    StatusGlyph(shape: .running, size: 11, pulses: true)
                }
                Text(verbatim: "\(shown.count)")
                    .font(KovanFont.interface(11))
                    .monospacedDigit()
                    .foregroundStyle(KovanColor.inkMuted)
                    .frame(minWidth: 14, alignment: .trailing)
            }
            .padding(.horizontal, 8)
            .frame(height: SidebarMetrics.groupHeight)
            .foregroundStyle(KovanColor.ink)
            .background(
                hovering || ui.selectedGroup == group.id ? KovanColor.surfaceHover : .clear,
                in: RoundedRectangle(cornerRadius: KovanRadius.sm)
            )
            .onHover { hovering = $0 }
            .kovanPointerCursor(ui.renaming != .group(group.id))
            .padding(.horizontal, 8)
            .padding(.top, isFirst ? 0 : SidebarMetrics.groupGap)
            .help(Text(verbatim: help(group, status)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel(group, count: shown.count, status: status))
            .accessibilityAddTraits(.isButton)
            .accessibilityValue(Text(kv: group.isCollapsed ? "a11y.collapsed" : "a11y.expanded"))
        }
    }

    /// The tooltip: the rule set unless it is the default, and what the autopilot says about the group.
    private func help(_ group: TabGroup, _ status: AutopilotGroupStatus?) -> String {
        let parts = [
            group.autopilotRules.ruleSet == .askOnly ? nil : ruleSetHint(group), status?.description,
        ]
        return parts.compactMap { $0 }.joined(separator: "\n")
    }

    /// "Otopilot kuralı: Serbest — model karar verir", for the tooltip.
    private func ruleSetHint(_ group: TabGroup) -> String {
        Strings.format("autopilot.rule.hint", group.autopilotRules.ruleSet.title)
    }

    @ViewBuilder
    private func title(_ group: TabGroup) -> some View {
        let font = KovanFont.interface(12.5, .semibold)
        if ui.renaming == .group(group.id) {
            InlineRenameField(initial: group.name, font: font) { ui.onFinishRename?(.group(group.id), $0) }
        } else {
            Text(verbatim: group.name).font(font).lineLimit(1)
        }
    }

    private func accessibilityLabel(_ group: TabGroup, count: Int, status: AutopilotGroupStatus?) -> String {
        var label = Strings.format("a11y.group", group.name, count)
        if let status { label += ", " + status.description }
        // The default says nothing; a group the autopilot may act in names its rule set.
        let ruleSet = group.autopilotRules.ruleSet
        return ruleSet == .askOnly ? label : label + ", " + Strings.format("autopilot.rule.hint", ruleSet.title)
    }
}

/// A session row of the outline: purpose tile, title, account badge and model, status dot and `⌘n`.
struct SidebarSessionRow: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarUIState.self) private var ui
    let sessionID: SessionID
    @State private var hovering = false

    var body: some View {
        if let session = model.sessions.sessions[sessionID] {
            let isActive = model.sessions.activeSessionID == session.id
            let account = model.accounts.account(session.meta.accountID)
            let mark = AttentionMark(session)
            content(session, isActive: isActive, account: account, mark: mark)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    isActive ? KovanColor.surfaceSelected : (hovering ? KovanColor.surfaceHover : .clear),
                    in: RoundedRectangle(cornerRadius: KovanRadius.md)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: KovanRadius.md)
                        .strokeBorder(isActive ? KovanColor.lineSelected : .clear)
                }
                .onHover { hovering = $0 }
                .kovanPointerCursor(ui.renaming != .session(session.id))
                // The tree line runs along the left edge of the children of a group.
                .padding(.leading, SidebarMetrics.childInset)
                .padding(.trailing, 8)
                .padding(.top, SidebarMetrics.rowGap)
                .overlay(alignment: .leading) {
                    KovanColor.line.frame(width: 1).padding(.leading, SidebarMetrics.treeLineX)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel(session, account, mark))
                .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        }
    }

    private func content(
        _ session: SessionRuntime, isActive: Bool, account: AccountProfile?, mark: AttentionMark?
    ) -> some View {
        HStack(spacing: 10) {
            IconView(KovanIcon(session.meta.purpose), size: 17)
                .foregroundStyle(KovanColor.purpose(session.meta.purpose))
                .frame(width: KovanSize.tile, height: KovanSize.tile)
                .background(
                    isActive ? KovanColor.surfaceSelected : KovanColor.surfaceTile,
                    in: RoundedRectangle(cornerRadius: KovanRadius.md))
            VStack(alignment: .leading, spacing: 3) {
                title(session)
                HStack(spacing: 6) {
                    AccountBadge(account)
                    Text(verbatim: session.meta.shortModelName ?? Strings.text("session.noModel"))
                        .kovanText(.caption)
                        .foregroundStyle(KovanColor.inkSecondary)
                        .lineLimit(1)
                    // The model name gives way first when the row is narrow.
                    SessionContextBadges(context: session.context).layoutPriority(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 5) {
                // The shape tells the status without its colour; an unread completion shows as a ring.
                StatusGlyph(
                    shape: mark?.shape ?? StatusShape(session.status), size: 12,
                    pulses: mark == nil && session.status == .running)
                Text(verbatim: model.shortcutIndex(of: session.id).map { "⌘\($0)" } ?? " ")
                    .font(KovanFont.mono(10.5))
                    .foregroundStyle(KovanColor.inkMuted)
            }
        }
    }

    @ViewBuilder
    private func title(_ session: SessionRuntime) -> some View {
        let font = KovanFont.interface(13, .medium)
        if ui.renaming == .session(session.id) {
            InlineRenameField(initial: session.meta.title, font: font) {
                ui.onFinishRename?(.session(session.id), $0)
            }
        } else {
            Text(verbatim: session.meta.title)
                .font(font)
                .foregroundStyle(KovanColor.ink)
                .lineLimit(1)
        }
    }

    private func accessibilityLabel(_ session: SessionRuntime, _ account: AccountProfile?, _ mark: AttentionMark?)
        -> String
    {
        var parts = [session.meta.title]
        if let account { parts.append(Strings.format("a11y.account", account.displayName)) }
        if let model = session.meta.modelDisplayName { parts.append(model) }
        parts.append(Strings.text(session.status.labelKey))
        // The other marks repeat what the status label already says.
        if let mark, mark == .unreadCompletion { parts.append(Strings.text(mark.labelKey)) }
        parts += SessionContextPresentation.accessibility(session.context)
        return parts.joined(separator: ", ")
    }
}

/// The context of a session after its model name (design §15.2, ADR-0024): the size of the changes, the
/// first listening port, the open pull request. Information only; the tooltip says more.
struct SessionContextBadges: View {
    let context: SessionContext

    var body: some View {
        HStack(spacing: 5) {
            if let diff = SessionContextPresentation.diffParts(context.diff) {
                HStack(spacing: 3) {
                    if let added = diff.added { Text(verbatim: added).foregroundStyle(KovanColor.diffAddInk) }
                    if let removed = diff.removed { Text(verbatim: removed).foregroundStyle(KovanColor.diffDelInk) }
                    if let files = diff.files { Text(verbatim: files).foregroundStyle(KovanColor.inkSecondary) }
                }
            }
            if let ports = SessionContextPresentation.portsText(context.ports) {
                Text(verbatim: ports).foregroundStyle(KovanColor.statusRunning)
            }
            if let pr = context.pullRequest {
                Text(verbatim: "#\(pr.number)").foregroundStyle(pr.isDraft ? KovanColor.inkMuted : KovanColor.honeyInk)
            }
            // A linked worktree whose branch is merged and which is clean: it could be removed (ADR-0031).
            if context.worktree?.isRemovable == true {
                Text(kv: "context.worktree.merged").foregroundStyle(KovanColor.inkSecondary)
            }
        }
        .font(KovanFont.mono(10.5))
        .lineLimit(1)
        .fixedSize()
        .help(SessionContextPresentation.help(context).map { Text(verbatim: $0) } ?? Text(verbatim: ""))
        .accessibilityHidden(true)
    }
}

/// Sizes of the outline's rows; they add up to the spacing of the design's sidebar.
enum SidebarMetrics {
    /// Height of a group header.
    static let groupHeight: CGFloat = 32
    /// Gap above a group header that follows another group.
    static let groupGap: CGFloat = 4
    /// Gap above a session row.
    static let rowGap: CGFloat = 2
    /// Height of a session row without its gap: 7 + 33 (title, 3, badge line) + 7.
    static let rowHeight: CGFloat = 47
    /// Distance from the cell's left edge to the session row (8 + 13 + 9).
    static let childInset: CGFloat = 30
    /// Distance from the cell's left edge to the tree line (8 + 13).
    static let treeLineX: CGFloat = 21
}

/// The quiet mark of a group row while the autopilot is on: paused by the user, paused by its budget, or a request
/// outside the rules that waits for the user.
struct AutopilotGroupMark: View {
    let status: AutopilotGroupStatus

    var body: some View {
        IconView(icon, size: 12)
            .foregroundStyle(ink)
            .accessibilityHidden(true)
    }

    private var icon: KovanIcon {
        switch status {
        case .paused(.user): .pause
        case .paused(.turnBudget), .paused(.timeBudget): .clock
        case .waitingForUser: .bell
        }
    }

    private var ink: Color {
        switch status {
        // Paused by the user is a state, not a warning; still it must be seen at a glance.
        case .paused(.user): KovanColor.ink
        case .paused(.turnBudget), .paused(.timeBudget): KovanColor.honeyInk
        case .waitingForUser: KovanColor.statusWaiting
        }
    }
}

extension AutopilotGroupStatus {
    /// The sentence for the tooltip and VoiceOver, in the user's language.
    var description: String {
        switch self {
        case .paused(let reason): Strings.text("autopilot.group.paused.\(reason.rawValue)")
        case .waitingForUser(let rule): Strings.format("autopilot.group.waiting", rule.reason)
        }
    }
}
