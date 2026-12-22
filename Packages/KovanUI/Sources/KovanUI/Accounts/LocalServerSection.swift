import KovanAgents
import KovanCore
import SwiftUI

/// The part of the account form for a model server on this Mac (ADR-0022): product, address, model, and
/// what to expect from a local model.
struct LocalServerSection: View {
    let form: LocalServerForm
    let addressIssue: String?
    let modelIssue: String?
    @FocusState private var focus: Field?

    private enum Field { case address, model }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(key: "accounts.local.server")
                HStack(spacing: 8) {
                    ForEach(LocalModelServer.Kind.allCases, id: \.self) { kind in kindChoice(kind) }
                }
            }
            addressField
            modelField
            Text(
                verbatim: Strings.format(
                    "accounts.local.note", form.kind.productName, form.kind.minimumVersion,
                    form.kind.recommendedContextThousands)
            )
            .font(KovanFont.interface(11.5))
            .foregroundStyle(KovanColor.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func kindChoice(_ kind: LocalModelServer.Kind) -> some View {
        let isSelected = kind == form.kind
        return Button {
            form.setKind(kind)
        } label: {
            Text(verbatim: kind.productName)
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

    private var addressField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "accounts.local.address")
            TextField(
                form.kind.defaultBaseURL.absoluteString,
                text: Binding(get: { form.address }, set: { form.setAddress($0) })
            )
            .focused($focus, equals: .address)
            .onSubmit { form.loadModels() }
            .disabled(!form.addressIsEditable)
            .modifier(FieldStyle(isInvalid: addressIssue != nil, isFocused: focus == .address))
            .opacity(form.addressIsEditable ? 1 : 0.6)
            if let addressIssue {
                note(addressIssue, color: KovanColor.statusFailed)
            } else {
                let hint = form.addressIsEditable ? "accounts.local.address.hint" : "accounts.local.address.codex"
                note(Strings.text(hint), color: KovanColor.inkMuted)
            }
        }
    }

    private var modelField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "accounts.local.model")
            HStack(spacing: 8) {
                TextField(
                    Strings.text("accounts.local.model.placeholder"),
                    text: Binding(get: { form.modelID }, set: { form.setModel($0) })
                )
                .focused($focus, equals: .model)
                .modifier(FieldStyle(isInvalid: modelIssue != nil, isFocused: focus == .model))
                if !form.models.isEmpty {
                    Menu {
                        ForEach(form.models) { model in
                            Button(model.id) { form.setModel(model.id) }
                        }
                    } label: {
                        IconView(.chevronDown)
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(KovanIconButtonStyle(kind: .secondary, size: .sm))
                    .accessibilityLabel(Text(kv: "accounts.local.model.choose"))
                }
                Button {
                    form.loadModels()
                } label: {
                    Text(kv: "accounts.local.model.fetch")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                .disabled(form.listState == .loading)
            }
            if let modelIssue {
                note(modelIssue, color: KovanColor.statusFailed)
            } else if let status = statusText {
                note(status.text, color: status.isError ? KovanColor.statusFailed : KovanColor.inkMuted)
            }
            if let advice = form.contextAdvice { LocalModelAdviceView(advice: advice) }
        }
    }

    /// What the last listing came to, in words.
    private var statusText: (text: String, isError: Bool)? {
        switch form.listState {
        case .idle: nil
        case .loading: (Strings.text("accounts.local.list.loading"), false)
        case .loaded: (Strings.format("accounts.local.list.loaded", form.models.count), false)
        case .failed(.notLoopback): (Strings.text("accounts.issue.localAddress"), true)
        case .failed(.unreachable): (Strings.format("accounts.local.list.unreachable", form.kind.productName), true)
        case .failed(.badResponse): (Strings.text("accounts.local.list.badResponse"), true)
        }
    }

    private func note(_ text: String, color: Color) -> some View {
        Text(verbatim: text)
            .font(KovanFont.interface(11.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
