import KovanCore
import SwiftUI

/// The autopilot's decision log screen (F7-CORE-02, ADR-0036 item 11): the switch, what is and is not recorded,
/// three numbers, the tables per group and per rule, deleting and exporting.
///
/// Presented by `App/` as an overlay of the main window, like the rules screen.
public struct AutopilotDecisionsView: View {
    @Bindable var model: AutopilotDecisionsScreenModel

    /// Creates the view.
    public init(model: AutopilotDecisionsScreenModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        GeometryReader { window in panel(windowHeight: window.size.height) }
    }

    /// The height of the scrolling content, as the rules screen's: it never pushes the footer out of a short window.
    static func contentHeight(inWindowOfHeight windowHeight: CGFloat) -> CGFloat {
        AutopilotRulesView.contentHeight(inWindowOfHeight: windowHeight)
    }

    private func panel(windowHeight: CGFloat) -> some View {
        OverlayPanel(
            width: 680, labelKey: "autopilot.decisions.title", onDismiss: { model.dismiss() },
            content: {
                OverlayHeader(icon: .shieldAlert, titleKey: "autopilot.decisions.title") { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        switchSection
                        content
                    }
                    .padding(16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Self.contentHeight(inWindowOfHeight: windowHeight))
                footer
            })
    }

    // MARK: Switch

    private var switchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(
                isOn: Binding(get: { model.keeps }, set: { model.setKeeps($0) })
            ) {
                Text(kv: "autopilot.decisions.keep")
                    .font(KovanFont.interface(13, .medium))
                    .foregroundStyle(KovanColor.inkStrong)
            }
            .toggleStyle(.checkbox)
            Text(kv: "autopilot.decisions.what")
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Numbers and tables

    @ViewBuilder
    private var content: some View {
        switch model.load {
        case .loading: message("autopilot.decisions.loading")
        case .failed: message("autopilot.decisions.failed", color: KovanColor.statusFailed)
        case .unavailable: message("autopilot.decisions.unavailable")
        case .loaded(let snapshot):
            if snapshot.total == 0 {
                message("autopilot.decisions.empty")
            } else {
                loaded(snapshot)
            }
        }
    }

    private func loaded(_ snapshot: AutopilotDecisionsScreenModel.Snapshot) -> some View {
        let summary = snapshot.summary
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                number("autopilot.decisions.approved", summary.approvedAutomatically)
                number("autopilot.decisions.asked", summary.asked)
                number("autopilot.decisions.denied", summary.denied)
            }
            if summary.unrestrictedApprovals > 0 {
                Text(
                    verbatim: Strings.format(
                        "autopilot.decisions.unrestricted", summary.unrestrictedShadowWouldAsk,
                        summary.unrestrictedApprovals)
                )
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.honeyInk)
                .fixedSize(horizontal: false, vertical: true)
            }
            groupTable
            ruleTable
            if snapshot.unreadable > 0 {
                Text(verbatim: Strings.format("autopilot.decisions.unreadable", snapshot.unreadable))
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func number(_ key: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: "\(value)")
                .font(KovanFont.mono(22, .semibold))
                .foregroundStyle(KovanColor.inkStrong)
            Text(kv: key)
                .font(KovanFont.interface(11.5))
                .foregroundStyle(KovanColor.inkSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .accessibilityElement(children: .combine)
    }

    private var groupTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "autopilot.decisions.byGroup")
            ForEach(Array(model.groupRows.enumerated()), id: \.offset) { _, row in
                let counts = row.counts
                let text = Strings.format(
                    "autopilot.decisions.groupCounts", counts.approvedAutomatically, counts.asked, counts.denied)
                tableRow(
                    row.name ?? Strings.text("autopilot.decisions.deletedGroup"), detail: text, isMono: false,
                    isMuted: row.name == nil)
            }
        }
    }

    private var ruleTable: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "autopilot.decisions.byRule")
            ForEach(model.ruleRows, id: \.rule) { row in
                tableRow(row.rule.rawValue, detail: "\(row.count)  ·  \(row.rule.reason)", isMono: true, isMuted: false)
            }
        }
    }

    private func tableRow(_ title: String, detail: String, isMono: Bool, isMuted: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: title)
                .font(isMono ? KovanFont.mono(12) : KovanFont.interface(12.5, .medium))
                .foregroundStyle(isMuted ? KovanColor.inkMuted : KovanColor.ink)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(verbatim: detail)
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.inkSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .accessibilityElement(children: .combine)
    }

    private func message(_ key: String, color: Color = KovanColor.inkSecondary) -> some View {
        Text(kv: key)
            .font(KovanFont.interface(12.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
    }

    // MARK: Footer

    @ViewBuilder
    private var footer: some View {
        if model.isConfirmingDelete {
            OverlayFooter {
                Text(kv: "autopilot.decisions.deleteQuestion")
                    .foregroundStyle(KovanColor.ink)
                Spacer(minLength: 0)
                Button {
                    model.cancelDelete()
                } label: {
                    Text(kv: "accounts.form.cancel")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                Button {
                    Task { await model.confirmDelete() }
                } label: {
                    Text(kv: "autopilot.decisions.deleteConfirm")
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            }
        } else {
            OverlayFooter {
                if model.operationFailed {
                    Text(kv: "autopilot.decisions.operationFailed").foregroundStyle(KovanColor.statusFailed)
                } else if let snapshot = model.snapshot {
                    Text(verbatim: Strings.format("autopilot.decisions.count", snapshot.total))
                }
                Spacer(minLength: 0)
                Button {
                    model.requestDelete()
                } label: {
                    Text(kv: "autopilot.decisions.delete")
                }
                .buttonStyle(KovanButtonStyle(kind: .ghost, size: .sm))
                .disabled((model.snapshot?.total ?? 0) == 0)
                .accessibilityLabel(Text(kv: "autopilot.decisions.delete"))
                Menu {
                    Button("Markdown") { Task { await model.export(.markdown) } }
                    Button("JSON") { Task { await model.export(.json) } }
                } label: {
                    Text(kv: "autopilot.decisions.export")
                }
                .menuStyle(.button)
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                .fixedSize()
                .disabled(model.snapshot == nil || model.isExporting)
                .accessibilityLabel(Text(kv: "autopilot.decisions.export"))
                Text(kv: "accounts.hint.close")
            }
        }
    }
}
