import KovanCore
import SwiftUI

/// The account profiles screen ("Hesaplar"): the list with add / edit / remove, the create form with
/// its hook review, and the removal confirmation.
///
/// Presented by `App/` as an overlay of the main window, like the palette and the launcher.
public struct AccountsView: View {
    let model: AccountsScreenModel

    private static let rowHeight: CGFloat = 60

    /// Creates the account profiles view.
    public init(model: AccountsScreenModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        OverlayPanel(
            width: 720, labelKey: "accounts.a11y.label", onDismiss: { model.dismiss() },
            content: {
                if let removal = model.removal {
                    removalConfirmation(removal)
                } else if let form = model.form {
                    ProfileFormView(
                        form: form, onClose: { model.closeForm() }, onOpenLogin: { model.openLoginSession($0) })
                } else {
                    list
                }
            })
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        OverlayHeader(icon: .account, titleKey: "accounts.title") {
            Button {
                model.beginCreate()
            } label: {
                HStack(spacing: 6) {
                    IconView(.plus, size: 14)
                    Text(kv: "accounts.add")
                }
            }
            .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
        }
        if model.accounts.isEmpty {
            VStack(spacing: 8) {
                IconView(.account, size: 20)
                    .foregroundStyle(KovanColor.inkSecondary)
                    .frame(width: 44, height: 44)
                    .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.lg))
                Text(kv: "launcher.empty.title")
                    .font(KovanFont.interface(14, .semibold))
                    .foregroundStyle(KovanColor.ink)
                    .padding(.top, 4)
                Text(kv: "accounts.empty.detail")
                    .font(KovanFont.interface(12.5))
                    .foregroundStyle(KovanColor.inkSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 64)
            .frame(maxWidth: .infinity)
            .frame(height: 220)
            .accessibilityElement(children: .combine)
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(model.accounts) { account in row(account) }
                }
                .padding(10)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(CGFloat(model.accounts.count), 5) * (Self.rowHeight + 2) + 18)
        }
        OverlayFooter {
            Text(verbatim: Strings.format("accounts.count", model.accounts.count))
            Spacer(minLength: 0)
            Text(kv: "accounts.hint.close")
        }
    }

    private func row(_ account: AccountProfile) -> some View {
        HStack(spacing: 12) {
            BadgeTile(account: account, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: account.displayName)
                    .font(KovanFont.interface(13.5, .medium))
                    .foregroundStyle(KovanColor.inkStrong)
                HStack(spacing: 6) {
                    Text(verbatim: account.agent.productName)
                    if let email = account.planLabel, account.linkedShortCode != nil {
                        Text(verbatim: "·")
                        Text(verbatim: email)
                    }
                    if let directory = account.configDirectory {
                        Text(verbatim: "·")
                        Text(verbatim: directory.abbreviatedPath)
                            .font(KovanFont.mono(11.5))
                            .truncationMode(.middle)
                    }
                }
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.inkSecondary)
                versionLine(account)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            rowActions(account)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .accessibilityElement(children: .contain)
    }

    private func rowActions(_ account: AccountProfile) -> some View {
        HStack(spacing: 8) {
            Button {
                model.testConnection(account)
            } label: {
                Text(kv: "accounts.test")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            .disabled(model.testing.contains(account.id) || !model.isSupported(account.agent))
            Button {
                model.openLoginSession(account)
            } label: {
                Text(kv: "accounts.login")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            .disabled(!model.isSupported(account.agent))
            Menu {
                Button {
                    model.beginEdit(account)
                } label: {
                    Text(kv: "accounts.edit")
                }
                Button {
                    model.beginReinstallHooks(account)
                } label: {
                    Text(kv: "accounts.reinstallHooks")
                }
                .disabled(!model.isSupported(account.agent))
                Button(role: .destructive) {
                    model.beginRemove(account)
                } label: {
                    Text(kv: "accounts.remove")
                }
            } label: {
                IconView(.more)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(KovanIconButtonStyle(kind: .secondary, size: .sm))
            .accessibilityLabel(Text(verbatim: account.displayName))
        }
    }

    @ViewBuilder
    private func versionLine(_ account: AccountProfile) -> some View {
        if model.testing.contains(account.id) {
            Text(kv: "accounts.testing").font(KovanFont.interface(11.5)).foregroundStyle(KovanColor.inkMuted)
        } else if let result = model.versionResults[account.id] {
            switch result {
            case .version(let version):
                Text(verbatim: Strings.format("accounts.version.ok", version))
                    .font(KovanFont.interface(11.5)).foregroundStyle(KovanColor.statusRunning)
            case .notFound:
                Text(kv: "accounts.version.notFound").font(KovanFont.interface(11.5)).foregroundStyle(
                    KovanColor.statusFailed)
            case .timedOut:
                Text(kv: "accounts.version.timedOut").font(KovanFont.interface(11.5)).foregroundStyle(
                    KovanColor.statusFailed)
            case .failed(let message):
                Text(verbatim: Strings.format("accounts.version.failed", message))
                    .font(KovanFont.interface(11.5)).foregroundStyle(KovanColor.statusFailed)
            }
        }
    }

    // MARK: Removal

    @ViewBuilder
    private func removalConfirmation(_ removal: ProfileRemoval) -> some View {
        let profile = removal.profile
        let open = model.openSessionCount(of: profile)
        OverlayHeader(icon: .close, titleKey: "accounts.remove") { EmptyView() }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                BadgeTile(account: profile, size: 32)
                Text(verbatim: Strings.format("accounts.remove.title", profile.displayName))
                    .font(KovanFont.interface(14, .semibold))
                    .foregroundStyle(KovanColor.inkStrong)
            }
            Text(kv: "accounts.remove.detail")
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if open > 0 {
                Text(verbatim: Strings.format("accounts.remove.openTabs", open))
                    .font(KovanFont.interface(12))
                    .foregroundStyle(KovanColor.inkStrong)
            }
            if model.ownsDirectory(of: profile) {
                Toggle(
                    isOn: Binding(
                        get: { removal.deletesDirectory }, set: { model.setRemovalDeletesDirectory($0) })
                ) {
                    Text(kv: "accounts.remove.deleteDirectory")
                        .font(KovanFont.interface(12.5, .medium))
                        .foregroundStyle(KovanColor.ink)
                }
                .toggleStyle(.checkbox)
            } else if let directory = profile.configDirectory {
                // A linked account: the directory is the user's own and stays.
                Text(verbatim: Strings.format("accounts.remove.linkedDirectory", directory.abbreviatedPath))
                    .font(KovanFont.interface(12))
                    .foregroundStyle(KovanColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if removal.deletesDirectory, let directory = profile.configDirectory {
                Text(verbatim: Strings.format("accounts.remove.deleteDirectory.warning", directory.abbreviatedPath))
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.statusFailed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        OverlayFooter {
            Spacer(minLength: 0)
            Button {
                model.cancelRemoval()
            } label: {
                Text(kv: "accounts.form.cancel")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            Button {
                model.confirmRemoval()
            } label: {
                Text(kv: "accounts.remove")
            }
            .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
        }
    }
}
