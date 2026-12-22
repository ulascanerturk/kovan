import KovanCore
import SwiftUI

/// The agent launcher (⌘T): account, model, working directory and group, then ⏎ starts.
///
/// Presented by `App/` as an overlay of the main window, like the palette; the keyboard is routed by
/// an ``OverlayKeyMonitor`` to ``AgentLauncherModel/handleKey(_:)``.
public struct AgentLauncherView: View {
    let model: AgentLauncherModel

    private static let rowHeight: CGFloat = 46

    /// Creates the launcher view.
    public init(model: AgentLauncherModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        OverlayPanel(
            width: 560, onDismiss: { model.onDismiss?() },
            content: {
                OverlayHeader(icon: .plus, titleKey: "launcher.title") { EmptyView() }
                if model.accounts.isEmpty {
                    emptyState
                } else {
                    form
                }
                footer
            })
    }

    // MARK: Form

    private var form: some View {
        VStack(alignment: .leading, spacing: 18) {
            accountSection
            modelSection
            directorySection
            if model.worktree.isOffered { WorktreeLauncherSection(model: model) }
            groupSection
        }
        .padding(16)
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "launcher.account", isFocused: model.field == .account)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.accounts) { account in
                            accountRow(account).id(account.id)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(CGFloat(model.accounts.count), 4) * (Self.rowHeight + 2) - 2)
                .onChange(of: model.selectedAccountID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }
    }

    private func accountRow(_ account: AccountProfile) -> some View {
        let isSelected = account.id == model.selectedAccountID
        let isSupported = model.isSupported(account)
        return Button {
            model.focus(.account)
            model.selectAccount(account.id)
        } label: {
            HStack(spacing: 12) {
                BadgeTile(account: account)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: account.displayName)
                        .font(KovanFont.interface(13.5, .medium))
                        .foregroundStyle(KovanColor.inkStrong)
                    Text(verbatim: subtitle(of: account))
                        .font(KovanFont.interface(12))
                        .foregroundStyle(KovanColor.inkSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                if !isSupported {
                    Text(kv: "accounts.agent.soon")
                        .font(KovanFont.interface(11.5))
                        .foregroundStyle(KovanColor.inkMuted)
                }
                if isSelected {
                    IconView(.check).foregroundStyle(KovanColor.inkStrong)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight)
            .background(
                isSelected ? KovanColor.surfaceSelected : .clear, in: RoundedRectangle(cornerRadius: KovanRadius.md)
            )
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(
                    isSelected ? KovanColor.lineSelected : .clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: KovanRadius.md))
            .kovanFocusRing(radius: KovanRadius.md, isInside: true)
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .disabled(!isSupported)
        .opacity(isSupported ? 1 : 0.5)
        .accessibilityLabel(
            Text(
                verbatim: [
                    account.displayName, subtitle(of: account), isSupported ? nil : Strings.text("accounts.agent.soon"),
                ]
                .compactMap { $0 }.joined(separator: ", "))
        )
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func subtitle(of account: AccountProfile) -> String {
        [account.agent.productName, account.planLabel].compactMap { $0 }.joined(separator: " · ")
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "launcher.model", isFocused: model.field == .model)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(model.modelChoices) { choice in
                        chip(choice)
                    }
                }
            }
            .scrollIndicators(.hidden)
            if let advice = model.localModelAdvice { LocalModelAdviceView(advice: advice) }
        }
    }

    private func chip(_ choice: AgentLauncherModel.ModelChoice) -> some View {
        let isSelected = choice.id == model.selectedModelChoiceID
        return Button {
            model.focus(.model)
            model.selectModelChoice(choice.id)
        } label: {
            Text(verbatim: choice.model == nil ? choice.title : shortModelName(choice.title))
                .font(KovanFont.interface(12, .medium))
                .foregroundStyle(isSelected ? KovanColor.inkStrong : KovanColor.inkSecondary)
                .padding(.horizontal, 12)
                .frame(height: KovanSize.controlSm)
                .background(isSelected ? KovanColor.surfaceSelected : .clear, in: Capsule())
                .overlay { Capsule().strokeBorder(isSelected ? KovanColor.lineSelected : KovanColor.lineStrong) }
                .contentShape(Capsule())
                .kovanFocusRing(radius: KovanSize.controlSm / 2, isInside: true)
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var directorySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "launcher.directory", isFocused: model.field == .directory)
            HStack(spacing: 10) {
                IconView(.folder).foregroundStyle(KovanColor.inkSecondary)
                Text(verbatim: model.directory.abbreviatedPath)
                    .kovanText(.monoSmall)
                    .foregroundStyle(KovanColor.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Task { await model.pickDirectory() }
                } label: {
                    Text(kv: "launcher.directory.choose")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            }
            .padding(.leading, 12)
            .padding(.trailing, 2)
            .frame(height: KovanSize.controlLg)
            .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.lineStrong) }
        }
    }

    private var groupSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "launcher.group", isFocused: model.field == .group)
            Menu {
                ForEach(model.groups) { group in
                    Button(group.name) {
                        model.focus(.group)
                        model.selectGroup(group.id)
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    IconView(.folder).foregroundStyle(KovanColor.inkSecondary)
                    Text(verbatim: model.selectedGroup?.name ?? "")
                        .font(KovanFont.interface(13))
                        .foregroundStyle(KovanColor.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    IconView(.chevronDown, size: 12, lineWidth: IconView.arrowLineWidth)
                        .foregroundStyle(KovanColor.inkMuted)
                }
                .padding(.horizontal, 12)
                .frame(height: KovanSize.controlLg)
                .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
                .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.lineStrong) }
                .contentShape(RoundedRectangle(cornerRadius: KovanRadius.md))
                .kovanFocusRing()
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .kovanPointerCursor()
            .disabled(model.groups.isEmpty)
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 8) {
            IconView(.shieldAlert, size: 20)
                .foregroundStyle(KovanColor.inkSecondary)
                .frame(width: 44, height: 44)
                .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.lg))
            Text(kv: "launcher.empty.title")
                .font(KovanFont.interface(14, .semibold))
                .foregroundStyle(KovanColor.ink)
                .padding(.top, 4)
            Text(kv: "launcher.empty.detail")
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 48)
        .frame(maxWidth: .infinity)
        .frame(height: 190)
        .accessibilityElement(children: .combine)
    }

    // MARK: Footer

    private var footer: some View {
        OverlayFooter {
            if model.accounts.isEmpty {
                Spacer(minLength: 0)
                Button {
                    model.onManageAccounts?()
                } label: {
                    HStack(spacing: 8) {
                        Text(kv: "launcher.empty.add")
                        ButtonKbd(text: "⏎")
                    }
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            } else {
                Text(kv: "launcher.hint.choose")
                Text(kv: "launcher.hint.field")
                Spacer(minLength: 0)
                Button {
                    model.onManageAccounts?()
                } label: {
                    Text(kv: "launcher.manage")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                Button {
                    model.start()
                } label: {
                    HStack(spacing: 8) {
                        Text(kv: "launcher.start")
                        ButtonKbd(text: "⏎")
                    }
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            }
        }
    }
}
