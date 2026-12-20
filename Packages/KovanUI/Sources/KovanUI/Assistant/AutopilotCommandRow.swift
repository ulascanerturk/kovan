import KovanCore
import SwiftUI

/// One line of the command list on the rules screen: the command, the files it points at with their digests and
/// state, the sandbox option, "approve the new content" and removal.
struct AutopilotCommandRow: View {
    let model: AutopilotRulesScreenModel
    let command: ApprovedCommand

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text(verbatim: command.text)
                    .font(KovanFont.mono(12.5))
                    .foregroundStyle(KovanColor.inkStrong)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    model.removeCommand(command.text)
                } label: {
                    IconView(.close, size: 14)
                }
                .buttonStyle(KovanIconButtonStyle(kind: .ghost, size: .sm))
                .padding(.vertical, -6)
                .accessibilityLabel(
                    Text(verbatim: Strings.format("autopilot.rules.commands.remove.a11y", command.text)))
            }
            files
            sandboxOption
            if model.hasStaleNotice(command) {
                Text(kv: "autopilot.rules.commands.changedWhileLooking")
                    .font(KovanFont.interface(11.5, .medium))
                    .foregroundStyle(KovanColor.honeyInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.canReapprove(command) {
                Button {
                    Task { await model.reapprove(command.text) }
                } label: {
                    Text(kv: "autopilot.rules.commands.reapprove")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                .disabled(model.isApproving(command))
                .accessibilityLabel(
                    Text(verbatim: Strings.format("autopilot.rules.commands.reapprove.a11y", command.text)))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: command.text))
    }

    // MARK: Files

    @ViewBuilder
    private var files: some View {
        switch model.filesState(of: command) {
        case .loading:
            caption("autopilot.rules.commands.loading")
        case .noProject:
            caption("autopilot.rules.commands.noProject")
        case .files(let statuses):
            if statuses.isEmpty {
                caption("autopilot.rules.commands.noFiles")
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(statuses.enumerated()), id: \.offset) { _, status in fileLine(status) }
                }
            }
        }
    }

    private func fileLine(_ status: AutopilotRulesEditing.FileStatus) -> some View {
        let state = Self.chip(for: status.state)
        return HStack(spacing: 8) {
            Text(verbatim: status.path)
                .font(KovanFont.mono(11.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let digest = Self.shortDigest(of: status) {
                Text(verbatim: digest)
                    .font(KovanFont.mono(11.5))
                    .foregroundStyle(KovanColor.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(kv: state.key)
                .font(KovanFont.interface(11, .semibold))
                .foregroundStyle(state.ink)
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(state.background, in: Capsule())
        }
        .accessibilityElement(children: .combine)
    }

    private func caption(_ key: String) -> some View {
        Text(kv: key)
            .font(KovanFont.interface(11.5))
            .foregroundStyle(KovanColor.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The digest a row shows, as the first 12 hex digits: the approved one; for a changed file the approved one and
    /// the one it has now, because that is what "approve the new content" records; for a file that has none yet
    /// the one it has now.
    static func shortDigest(of status: AutopilotRulesEditing.FileStatus) -> String? {
        switch status.state {
        case .changed(let current):
            guard let approved = status.approved else { return short(current) }
            return short(approved) + " → " + short(current)
        case .unrecorded(let current): return short(status.approved ?? current)
        case .unchanged, .missing, .unusable: return status.approved.map(short)
        }
    }

    private static func short(_ digest: String) -> String {
        let hex = digest.hasPrefix("sha256:") ? String(digest.dropFirst("sha256:".count)) : digest
        return String(hex.prefix(12))
    }

    /// The label and colours of a file state's chip.
    static func chip(for state: AutopilotRulesEditing.FileState) -> (key: String, ink: Color, background: Color) {
        switch state {
        case .unchanged: ("autopilot.rules.file.unchanged", KovanColor.statusRunning, KovanColor.statusRunningSoft)
        case .changed: ("autopilot.rules.file.changed", KovanColor.statusWaiting, KovanColor.statusWaitingSoft)
        case .missing: ("autopilot.rules.file.missing", KovanColor.statusFailed, KovanColor.statusFailedSoft)
        case .unrecorded: ("autopilot.rules.file.unrecorded", KovanColor.statusWaiting, KovanColor.statusWaitingSoft)
        case .unusable: ("autopilot.rules.file.unusable", KovanColor.statusFailed, KovanColor.statusFailedSoft)
        }
    }

    // MARK: Sandbox option

    private var sandboxOption: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(
                isOn: Binding(
                    get: { command.allowsSandboxEscape },
                    set: { model.setSandboxEscape($0, for: command.text) })
            ) {
                Text(kv: "autopilot.rules.commands.sandbox")
                    .font(KovanFont.interface(12.5, .medium))
                    .foregroundStyle(KovanColor.ink)
            }
            .toggleStyle(.checkbox)
            if command.allowsSandboxEscape {
                Text(kv: "autopilot.rules.commands.sandbox.warning")
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.honeyInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 22)
            }
        }
    }
}
