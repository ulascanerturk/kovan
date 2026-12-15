import KovanCore
import SwiftUI

/// The launcher's "open in a worktree" rows (design §15.13): the box, the name, where the worktree goes
/// and — when the project has one — its setup script, which runs only when the user leaves it ticked.
struct WorktreeLauncherSection: View {
    let model: AgentLauncherModel
    @FocusState private var isNameFocused: Bool

    private var choice: WorktreeChoice { model.worktree }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "launcher.worktree", isFocused: model.field == .worktree)
            Toggle(
                isOn: Binding(
                    get: { choice.isOn },
                    set: {
                        model.focus(.worktree)
                        choice.setOn($0)
                    })
            ) {
                Text(kv: "launcher.worktree.toggle")
                    .font(KovanFont.interface(12.5, .medium))
                    .foregroundStyle(KovanColor.ink)
            }
            .toggleStyle(.checkbox)
            if choice.isOn {
                nameField
                if let script = choice.setupScript { scriptRows(script) }
            }
        }
        .onChange(of: model.field) { _, field in isNameFocused = field == .worktree && choice.isOn }
        .onChange(of: choice.isOn) { _, isOn in isNameFocused = isOn }
        .onAppear { isNameFocused = model.field == .worktree && choice.isOn }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(
                Strings.text("launcher.worktree.name.placeholder"),
                text: Binding(get: { choice.name }, set: { choice.setName($0) })
            )
            .focused($isNameFocused)
            .onChange(of: isNameFocused) { _, focused in if focused { model.focus(.worktree) } }
            .modifier(FieldStyle(isInvalid: choice.visibleIssue != nil, isFocused: isNameFocused))
            .accessibilityLabel(Text(kv: "launcher.worktree.name.placeholder"))
            if let issue = choice.visibleIssue {
                Text(verbatim: issue.message)
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.statusFailed)
            } else if let directory = choice.directory {
                Text(
                    verbatim: Strings.format(
                        choice.branchExists ? "launcher.worktree.existingBranch" : "launcher.worktree.newBranch",
                        directory.abbreviatedPath)
                )
                .kovanText(.monoSmall)
                .foregroundStyle(KovanColor.inkMuted)
                .lineLimit(1)
                .truncationMode(.middle)
            }
        }
    }

    private func scriptRows(_ script: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(get: { choice.runsSetup }, set: { choice.runsSetup = $0 })) {
                    Text(verbatim: Strings.format("launcher.worktree.runSetup", WorktreeScript.setup.path))
                        .font(KovanFont.interface(12.5))
                        .foregroundStyle(KovanColor.ink)
                }
                .toggleStyle(.checkbox)
                Spacer(minLength: 0)
                Button {
                    choice.showsScript.toggle()
                } label: {
                    Text(kv: choice.showsScript ? "launcher.worktree.hideScript" : "launcher.worktree.showScript")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            }
            if choice.showsScript {
                ScrollView {
                    Text(verbatim: script)
                        .kovanText(.monoSmall)
                        .foregroundStyle(KovanColor.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(maxHeight: 120)
                .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
                .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.lineStrong) }
            }
            Text(kv: "launcher.worktree.setupHint")
                .font(KovanFont.interface(11.5))
                .foregroundStyle(KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension WorktreeNaming.Issue {
    /// What to tell the user about a name that cannot be used.
    var message: String {
        switch self {
        case .empty: Strings.text("launcher.worktree.issue.empty")
        case .tooLong: Strings.format("launcher.worktree.issue.tooLong", WorktreeNaming.maximumLength)
        case .invalid: Strings.text("launcher.worktree.issue.invalid")
        }
    }
}
