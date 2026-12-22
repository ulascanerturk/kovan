import KovanAgents
import SwiftUI

/// The part of the new-account form that chooses where the account comes from: an account that
/// already exists on this Mac — picked from the list or named by its short code — a new profile, or a
/// model server on this Mac instead of an account (ADR-0022).
struct ExistingAccountSection: View {
    let form: ProfileFormModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "accounts.link.source")
            HStack(spacing: 8) {
                if form.offersLinking { sourceChoice(.existing, "accounts.link.existing") }
                sourceChoice(.new, "accounts.link.new")
                if form.offersLocal { sourceChoice(.local, "accounts.local.source") }
            }
            if form.isLinking {
                accountList
                shortCodeField
                Text(kv: "accounts.link.hint")
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sourceChoice(_ source: ProfileFormModel.Source, _ key: String) -> some View {
        let isSelected = form.source == source
        return Button {
            form.setSource(source)
        } label: {
            Text(kv: key)
                .font(KovanFont.interface(12.5, .medium))
                .foregroundStyle(isSelected ? KovanColor.inkStrong : KovanColor.inkSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(
                    isSelected ? KovanColor.surfaceSelected : KovanColor.surfaceTile,
                    in: RoundedRectangle(cornerRadius: KovanRadius.md)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: KovanRadius.md)
                        .strokeBorder(isSelected ? KovanColor.lineSelected : KovanColor.lineStrong)
                }
                .kovanFocusRing()
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var accountList: some View {
        if form.existingAccounts.isEmpty {
            Text(kv: "accounts.link.none")
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(form.existingAccounts) { account in row(account) }
                }
            }
            .frame(maxHeight: min(CGFloat(form.existingAccounts.count) * 44, 180))
        }
    }

    private func row(_ account: ExistingClaudeAccount) -> some View {
        let isSelected = form.selectedExisting?.id == account.id
        return Button {
            form.selectExisting(account)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: account.shortCode)
                        .kovanText(.terminal)
                        .foregroundStyle(KovanColor.inkStrong)
                    Text(verbatim: Self.identity(of: account))
                        .font(KovanFont.interface(11.5))
                        .foregroundStyle(account.isSignedIn ? KovanColor.inkSecondary : KovanColor.inkMuted)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(KovanColor.inkStrong)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            .background(
                isSelected ? KovanColor.surfaceSelected : KovanColor.surfaceTile,
                in: RoundedRectangle(cornerRadius: KovanRadius.md)
            )
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.md)
                    .strokeBorder(isSelected ? KovanColor.lineSelected : .clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: KovanRadius.md))
            .kovanFocusRing(radius: KovanRadius.md, isInside: true)
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .accessibilityLabel(Text(verbatim: account.shortCode + ", " + Self.identity(of: account)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Who is signed in: the e-mail address and the organisation, or that nobody is.
    static func identity(of account: ExistingClaudeAccount) -> String {
        guard let email = account.emailAddress else { return Strings.text("accounts.link.notSignedIn") }
        return [email, account.organizationName].compactMap { $0 }.joined(separator: " · ")
    }

    private var shortCodeField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(
                    Strings.text("accounts.link.shortCode.placeholder"),
                    text: Binding(get: { form.shortCode }, set: { form.setShortCode($0) })
                )
                .onSubmit { form.findShortCode() }
                .modifier(FieldStyle(isInvalid: form.shortCodeMessage != nil))
                .kovanText(.terminal)
                Button {
                    form.findShortCode()
                } label: {
                    Text(kv: "accounts.link.find")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            }
            if let message = form.shortCodeMessage {
                Text(verbatim: message).font(KovanFont.interface(11.5)).foregroundStyle(KovanColor.statusFailed)
            }
        }
    }
}
