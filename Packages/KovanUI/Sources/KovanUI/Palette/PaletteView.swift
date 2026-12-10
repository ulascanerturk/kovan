import KovanCore
import SwiftUI

/// The ⌘K palette: a dimmed backdrop and a centred panel with the search field, the target strip
/// of the model and account scopes, the grouped results and a footer of key hints.
///
/// Presented by `App/` as an overlay of the main window; clicking the backdrop or pressing `esc`
/// calls ``PaletteModel/onDismiss``.
public struct PaletteView: View {
    let model: PaletteModel

    @State private var hoveredID: String?

    /// Creates the palette view.
    public init(model: PaletteModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        ZStack(alignment: .top) {
            KovanColor.scrim
                .contentShape(Rectangle())
                .onTapGesture { model.onDismiss?() }
                .accessibilityHidden(true)
            panel
                .padding(.top, KovanMetrics.paletteTopInset)
        }
        .ignoresSafeArea()
    }

    private var panel: some View {
        VStack(spacing: 0) {
            searchRow
            if let target = model.target { targetStrip(target) }
            content
            footer
        }
        .frame(width: KovanMetrics.paletteWidth)
        .background(KovanColor.surfaceOverlay)
        .clipShape(RoundedRectangle(cornerRadius: KovanMetrics.paletteRadius))
        .overlay {
            RoundedRectangle(cornerRadius: KovanMetrics.paletteRadius).strokeBorder(KovanColor.lineStrong)
        }
        .kovanOverlayShadow()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(kv: "palette.a11y.label"))
        .accessibilityAddTraits(.isModal)
    }

    // MARK: Search

    private var searchRow: some View {
        HStack(spacing: 12) {
            IconView(.search, size: 18).foregroundStyle(KovanColor.inkSecondary)
            if model.scope != .all {
                Text(kv: model.scope.labelKey)
                    .font(KovanFont.interface(12, .semibold))
                    .foregroundStyle(KovanColor.honeyInk)
                    .padding(.horizontal, KovanSpace.s2)
                    .frame(height: 24)
                    .background(KovanColor.honeySoft, in: RoundedRectangle(cornerRadius: KovanRadius.sm))
            }
            PaletteSearchField(
                text: Binding(get: { model.query }, set: { model.setQuery($0) }),
                placeholder: Strings.text("palette.placeholder"),
                onMove: { model.moveSelection(by: $0) },
                onSubmit: { model.runSelected() },
                onSubmitInNewTab: { model.runSelected(inNewTab: true) },
                onCancel: { model.onDismiss?() },
                onTab: { model.cycleScope(forward: $0) },
                onBackspaceEmpty: { model.backspaceOnEmptyQuery() }
            )
            .frame(height: 24)
            Kbd(text: "esc")
        }
        .padding(.horizontal, KovanSpace.s4)
        .frame(height: KovanMetrics.paletteSearchHeight)
        .overlay(alignment: .bottom) { KovanColor.line.frame(height: 1) }
    }

    private func targetStrip(_ target: PaletteTarget) -> some View {
        HStack(spacing: 8) {
            Text(kv: "palette.target.title")
            IconView(target.icon, size: 12)
                .foregroundStyle(target.tint)
                .frame(width: 20, height: 20)
                .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.xs))
            Text(verbatim: target.title)
                .font(KovanFont.interface(12, .medium))
                .foregroundStyle(KovanColor.ink)
            Text(verbatim: "· \(target.detail)").lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(KovanFont.interface(12))
        .foregroundStyle(KovanColor.inkSecondary)
        .padding(.horizontal, 16)
        .frame(height: KovanMetrics.paletteBarHeight)
        .background(KovanColor.surfaceChrome)
        .overlay(alignment: .bottom) { KovanColor.line.frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    // MARK: Results

    @ViewBuilder
    private var content: some View {
        if let empty = model.emptyState {
            emptyState(empty)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: PaletteLayout.rowSpacing) {
                        ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, section in
                            sectionHeader(section.section, isFirst: index == 0)
                            ForEach(section.rows) { row in
                                PaletteRowView(
                                    row: row,
                                    isSelected: row.id == model.selectedID,
                                    onRun: { model.run(row.id) },
                                    onHover: {
                                        hoveredID = row.id
                                        model.select(row.id)
                                    }
                                )
                                .id(row.id)
                            }
                        }
                    }
                    .padding(PaletteLayout.listPadding)
                }
                .frame(height: min(model.listContentHeight, KovanMetrics.paletteListMaxHeight))
                .onChange(of: model.selectedID) { _, id in
                    // The pointer moved the highlight; scrolling under it would chase the pointer.
                    guard let id, id != hoveredID else { return }
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private func sectionHeader(_ section: PaletteSection, isFirst: Bool) -> some View {
        Text(kv: section.titleKey)
            .kovanText(.overline)
            .foregroundStyle(KovanColor.inkMuted)
            .frame(height: PaletteLayout.headerTextHeight)
            .padding(.top, isFirst ? PaletteLayout.firstHeaderTopPadding : PaletteLayout.headerTopPadding)
            .padding(.bottom, PaletteLayout.headerBottomPadding)
            .padding(.horizontal, 10)
            .accessibilityAddTraits(.isHeader)
    }

    private func emptyState(_ state: PaletteEmptyState) -> some View {
        let keys = Self.emptyStateKeys(state)
        return VStack(spacing: 6) {
            Text(kv: keys.title)
                .font(KovanFont.interface(13.5, .medium))
                .foregroundStyle(KovanColor.ink)
            Text(kv: keys.detail)
                .kovanText(.small)
                .foregroundStyle(KovanColor.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity)
        .frame(height: 150)
        .accessibilityElement(children: .combine)
    }

    /// The catalog keys of the empty state's title and explanation.
    static func emptyStateKeys(_ state: PaletteEmptyState) -> (title: String, detail: String) {
        switch state {
        case .noResults: ("palette.empty.noResults.title", "palette.empty.noResults.detail")
        case .unavailable(let scope):
            ("palette.empty.\(scope.rawValue).title", "palette.empty.\(scope.rawValue).detail")
        case .nothingOpen(.files): ("palette.empty.files.title", "palette.empty.files.detail")
        case .nothingOpen: ("palette.empty.nothing.title", "palette.empty.nothing.detail")
        case .needsAgentTab: ("palette.empty.target.title", "palette.empty.target.detail")
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 18) {
            Text(kv: "palette.hint.navigate")
            Text(kv: model.scope == .models || model.scope == .accounts ? "palette.hint.runHere" : "palette.hint.run")
            if model.scope == .models || model.scope == .accounts { Text(kv: "palette.hint.newTab") }
            Text(kv: "palette.hint.scope")
            Spacer(minLength: 0)
            Text(verbatim: Strings.format("palette.count", model.rows.count))
        }
        .kovanText(.caption)
        .foregroundStyle(KovanColor.inkSecondary)
        .padding(.horizontal, 16)
        .frame(height: KovanMetrics.paletteBarHeight)
        .background(KovanColor.surfaceChrome)
        .overlay(alignment: .top) { KovanColor.line.frame(height: 1) }
        .accessibilityHidden(true)
    }
}
