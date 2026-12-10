import KovanCore
import SwiftUI

/// The 64-point header of the active session: purpose tile, title, status pill, directory and branch,
/// and the model and account controls.
struct PaneHeaderView: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        let account = model.accounts.account(session.meta.accountID)
        HStack(spacing: 14) {
            IconView(KovanIcon(session.meta.purpose), size: 20)
                .foregroundStyle(KovanColor.purpose(session.meta.purpose))
                .frame(width: 38, height: 38)
                .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(verbatim: session.meta.title)
                        .kovanText(.title)
                        .foregroundStyle(KovanColor.inkStrong)
                        .lineLimit(1)
                    StatusPill(status: session.status)
                }
                Text(verbatim: locationLine)
                    .kovanText(.monoSmall)
                    .foregroundStyle(KovanColor.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)

            if session.meta.agent != .none {
                Menu {
                    ModelMenuContent(model: model)
                } label: {
                    HStack(spacing: KovanSpace.s2) {
                        IconView(.model).foregroundStyle(KovanColor.inkSecondary)
                        Text(verbatim: session.meta.modelDisplayName ?? Strings.text("session.noModel"))
                            .fontWeight(.medium)
                        IconView(.chevronDown, size: 12, lineWidth: IconView.arrowLineWidth)
                            .foregroundStyle(KovanColor.inkMuted)
                    }
                    .pickerButtonStyle()
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .kovanPointerCursor()
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(Text(kv: "pane.model"))
                .accessibilityValue(session.meta.modelDisplayName ?? Strings.text("session.noModel"))

                Menu {
                    AccountMenuContent(model: model)
                } label: {
                    HStack(spacing: KovanSpace.s2) {
                        AccountBadge(account, size: 18)
                        Text(verbatim: account?.displayName ?? Strings.text("session.noAccount"))
                            .fontWeight(.medium)
                        IconView(.chevronDown, size: 12, lineWidth: IconView.arrowLineWidth)
                            .foregroundStyle(KovanColor.inkMuted)
                    }
                    .pickerButtonStyle()
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .kovanPointerCursor()
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(Text(kv: "pane.account"))
                .accessibilityValue(account?.displayName ?? Strings.text("session.noAccount"))
            }

            // The gear opens the settings of this terminal: its name, icon and group.
            Button {
                model.onOpenTerminalSettings?(session.id)
            } label: {
                IconView(.settings)
            }
            .buttonStyle(KovanIconButtonStyle(kind: .secondary, size: .lg))
            .accessibilityLabel(Text(kv: "terminalSettings.title"))
        }
        .padding(.horizontal, 20)
        .frame(height: KovanMetrics.paneHeaderHeight)
        .background(KovanColor.surfaceGround)
        .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1) }
    }

    private var locationLine: String {
        var line = session.meta.workingDirectory.abbreviatedPath
        if let branch = session.meta.gitBranch, !branch.isEmpty {
            line += "  ·  ⎇ \(branch)"
        }
        // In a shell tab the command that is running; an agent tab's foreground process is the agent itself.
        if session.meta.agent == .none, let command = session.foregroundProcess?.name, !command.isEmpty {
            line += "  ·  ▸ \(command)"
        }
        return line
    }
}
