import KovanCore
import SwiftUI

/// The sidebar: account filter chips, the tree of tab groups and sessions, and the group actions.
public struct SidebarView: View {
    @Environment(AppModel.self) private var model

    /// Creates the sidebar.
    public init() {}

    /// The view hierarchy.
    public var body: some View {
        VStack(spacing: 0) {
            filterSection
            HStack {
                SectionLabel(key: "sidebar.groups.title")
                Spacer()
                Text(verbatim: Strings.format("sidebar.groups.count", model.visibleSessionCount))
                    .font(KovanFont.interface(11))
                    .monospacedDigit()
                    .foregroundStyle(KovanColor.inkMuted)
            }
            .padding(EdgeInsets(top: 8, leading: 14, bottom: 6, trailing: 14))

            SidebarOutline(model: model)

            footer
        }
        .kovanText(.body)
        .background(KovanColor.surfaceChrome)
    }

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.accounts.limitedAccounts.isEmpty {
                Button {
                    model.onOpenAccountLimits?()
                } label: {
                    HStack(spacing: KovanSpace.s2) {
                        IconView(.clock)
                        Text(kv: "sidebar.limits.all")
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                .padding(.bottom, 4)
            }
            SectionLabel(key: "sidebar.filter.title")
            FlowLayout(spacing: 6) {
                // A chip carries a waiting mark while a session of its own waits; "All", while a hidden one does.
                FilterChip(
                    label: Strings.text("sidebar.filter.all"), account: nil, isOn: model.workspace.accountFilter == nil,
                    waiting: model.hiddenWaitingMark
                ) {
                    model.setAccountFilter(nil)
                }
                ForEach(model.accounts.accounts) { account in
                    FilterChip(
                        label: account.displayName,
                        account: account,
                        isOn: model.workspace.accountFilter == account.id,
                        waiting: model.waitingMark(of: account.id)
                    ) {
                        model.setAccountFilter(account.id)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 10, trailing: 14))
    }

    private var footer: some View {
        HStack(spacing: KovanSpace.s2) {
            Button {
                model.newGroup(named: Strings.text("sidebar.newGroup.defaultName"))
            } label: {
                HStack(spacing: KovanSpace.s2) {
                    IconView(.folderPlus)
                    Text(kv: "sidebar.newGroup")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(KovanButtonStyle(kind: .ghost, size: .md))

            Button {
                model.onOpenAccounts?()
            } label: {
                IconView(.settings)
            }
            .buttonStyle(KovanIconButtonStyle(kind: .secondary))
            .accessibilityLabel(Text(kv: "sidebar.settings"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { KovanColor.line.frame(height: 1) }
    }
}

/// Lays children out in rows, wrapping to the next row when the width is used up.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(subviews, width: bounds.width)
        for (index, origin) in arrangement.origins.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: .unspecified
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], width: CGFloat, height: CGFloat)
    {
        var origins: [CGPoint] = []
        var cursor = CGPoint.zero
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if cursor.x > 0, cursor.x + size.width > width {
                cursor = CGPoint(x: 0, y: cursor.y + rowHeight + spacing)
                rowHeight = 0
            }
            origins.append(cursor)
            cursor.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, cursor.x - spacing)
        }
        return (origins, usedWidth, cursor.y + rowHeight)
    }
}
