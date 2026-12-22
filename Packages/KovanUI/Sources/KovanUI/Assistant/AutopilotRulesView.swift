import KovanCore
import SwiftUI

/// The autopilot's rules screen of one tab group (F7-UI-03, ADR-0036 "kurallar ekranı", design §15.11): the rule
/// set, the project directory the files are measured against, the command list and the extra protected paths.
///
/// Presented by `App/` as an overlay of the main window, like the account profiles and the remote machines.
public struct AutopilotRulesView: View {
    @Bindable var model: AutopilotRulesScreenModel
    @FocusState private var focus: Field?

    fileprivate enum Field: Hashable {
        case command, path, turns, minutes
    }

    /// Creates the rules view.
    public init(model: AutopilotRulesScreenModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        GeometryReader { window in panel(windowHeight: window.size.height) }
            .onChange(of: model.groupExists) { _, exists in if !exists { model.dismiss() } }
            .onChange(of: model.rules) { _, _ in model.refreshIfStale() }
            .onChange(of: model.selectedDirectory) { _, _ in model.refreshIfStale() }
    }

    /// The height of the scrolling content: 690 pt at most, and never more than the window leaves below the
    /// panel's top inset, its header and its footer, so that the footer stays on screen in a short window.
    static func contentHeight(inWindowOfHeight windowHeight: CGFloat) -> CGFloat {
        let chrome = KovanMetrics.paletteTopInset + 52 + 52 + 24
        return max(200, min(690, windowHeight - chrome))
    }

    private func panel(windowHeight: CGFloat) -> some View {
        OverlayPanel(
            width: 760, onDismiss: { model.dismiss() },
            content: {
                OverlayHeader(icon: .shieldAlert, titleKey: "autopilot.rules.title") {
                    if let group = model.group {
                        Text(verbatim: group.name)
                            .font(KovanFont.interface(12.5, .medium))
                            .foregroundStyle(KovanColor.inkSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 240, alignment: .trailing)
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ruleSetSection
                        budgetSection
                        projectSection
                        commandsSection
                        protectedSection
                    }
                    .padding(16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: Self.contentHeight(inWindowOfHeight: windowHeight))
                OverlayFooter {
                    Text(
                        verbatim: Strings.format(
                            "autopilot.rules.count", model.rules.commands.count, model.rules.extraProtectedPaths.count))
                    Spacer(minLength: 0)
                    Text(kv: "accounts.hint.close")
                }
            }
        )
    }

    // MARK: Rule set

    private var ruleSetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "autopilot.rules.ruleSet")
            VStack(spacing: 4) {
                ForEach(AutopilotRuleSet.allCases, id: \.self) { ruleSet in ruleSetRow(ruleSet) }
            }
            note("autopilot.rules.ruleSet.note", color: KovanColor.inkMuted)
        }
    }

    private func ruleSetRow(_ ruleSet: AutopilotRuleSet) -> some View {
        let isCurrent = model.rules.ruleSet == ruleSet
        return Button {
            Task { await model.setRuleSet(ruleSet) }
        } label: {
            HStack(spacing: 10) {
                IconView(.check, size: 14)
                    .foregroundStyle(KovanColor.honeyInk)
                    .opacity(isCurrent ? 1 : 0)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(verbatim: ruleSet.title)
                    .font(KovanFont.interface(13, .medium))
                    .foregroundStyle(KovanColor.inkStrong)
                    .lineLimit(1)
                    .frame(width: 250, alignment: .leading)
                Text(verbatim: ruleSet.summary)
                    .font(KovanFont.interface(12))
                    .foregroundStyle(KovanColor.inkSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isCurrent ? KovanColor.surfaceSelected : KovanColor.surfaceTile, in: tile)
            .overlay { tile.strokeBorder(isCurrent ? KovanColor.lineSelected : .clear) }
            .contentShape(tile)
            .kovanFocusRing()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(ruleSet.title). \(ruleSet.summary)"))
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
    }

    private var tile: RoundedRectangle { RoundedRectangle(cornerRadius: KovanRadius.md) }

    // MARK: Budget

    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "autopilot.rules.budget")
            HStack(alignment: .top, spacing: 16) {
                budgetField(
                    "autopilot.rules.budget.turns", text: $model.budgetTurnsDraft, field: .turns,
                    isInvalid: model.turnsBudgetIsInvalid, issue: "autopilot.rules.budget.issue.turns")
                budgetField(
                    "autopilot.rules.budget.minutes", text: $model.budgetMinutesDraft, field: .minutes,
                    isInvalid: model.minutesBudgetIsInvalid, issue: "autopilot.rules.budget.issue.minutes")
                Spacer(minLength: 0)
            }
            note("autopilot.rules.budget.note", color: KovanColor.inkMuted)
        }
    }

    private func budgetField(
        _ labelKey: String, text: Binding<String>, field: Field, isInvalid: Bool, issue: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(kv: labelKey)
                .font(KovanFont.interface(12, .medium))
                .foregroundStyle(KovanColor.inkSecondary)
            TextField("0", text: text)
                .focused($focus, equals: field)
                .modifier(FieldStyle(isInvalid: isInvalid, isFocused: focus == field))
                .font(KovanFont.mono(12.5))
                .frame(width: 120)
                .autocorrectionDisabled()
                .accessibilityLabel(Text(kv: labelKey))
            if isInvalid {
                note(issue, color: KovanColor.statusFailed).frame(width: 260, alignment: .leading)
            }
        }
    }

    // MARK: Project directory

    private var projectSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "autopilot.rules.project")
            if let selected = model.selectedDirectory {
                directoryMenu(selected: selected)
                note("autopilot.rules.project.note", color: KovanColor.inkMuted)
            } else {
                note("autopilot.rules.project.none", color: KovanColor.inkSecondary)
            }
        }
    }

    private func directoryMenu(selected: URL) -> some View {
        Menu {
            ForEach(model.directories, id: \.path) { directory in
                Button {
                    model.selectDirectory(directory)
                } label: {
                    Text(verbatim: Self.display(directory))
                }
            }
        } label: {
            HStack(spacing: 8) {
                IconView(.folder, size: 14).foregroundStyle(KovanColor.inkSecondary)
                Text(verbatim: Self.display(selected))
                    .font(KovanFont.mono(12.5))
                    .foregroundStyle(KovanColor.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                IconView(.chevronDown, size: 12).foregroundStyle(KovanColor.inkMuted)
            }
            .padding(.horizontal, 12)
            .frame(height: KovanSize.controlLg)
            .background(KovanColor.surfaceRaised, in: tile)
            .overlay { tile.strokeBorder(KovanColor.lineControl) }
            .contentShape(tile)
            .kovanFocusRing()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel(Text(kv: "autopilot.rules.project"))
        .accessibilityValue(Text(verbatim: Self.display(selected)))
    }

    /// The directory with the home directory abbreviated to `~`.
    static func display(_ directory: URL) -> String {
        (directory.path as NSString).abbreviatingWithTildeInPath
    }

    // MARK: Commands

    private var commandsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                FieldLabel(key: "autopilot.rules.commands")
                Spacer(minLength: 8)
                Button {
                    model.refreshByUser()
                } label: {
                    Text(kv: "autopilot.rules.commands.refresh")
                }
                .buttonStyle(KovanButtonStyle(kind: .ghost, size: .sm))
                .accessibilityLabel(Text(kv: "autopilot.rules.commands.refresh.a11y"))
            }
            if model.rules.commands.isEmpty {
                note("autopilot.rules.commands.empty", color: KovanColor.inkSecondary)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 6) {
                    ForEach(model.rules.commands, id: \.lineKey) { command in
                        AutopilotCommandRow(model: model, command: command)
                    }
                }
            }
            addCommandField
        }
    }

    private var addCommandField: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Always visible, and above the field so that it is read before a line is typed: what an approved
            // command can do (ADR-0036).
            riskNote
            HStack(spacing: 8) {
                TextField("make test", text: $model.commandDraft)
                    .focused($focus, equals: .command)
                    .onSubmit(addCommand)
                    .modifier(FieldStyle(isInvalid: model.commandRefusal != nil, isFocused: focus == .command))
                    .font(KovanFont.mono(12.5))
                    .autocorrectionDisabled()
                    .accessibilityLabel(Text(kv: "autopilot.rules.commands.field"))
                Button(action: addCommand) {
                    Text(kv: model.isAdding ? "autopilot.rules.commands.adding" : "autopilot.rules.commands.add")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .md))
                .disabled(model.isAdding)
            }
            if let refusal = model.commandRefusal {
                Text(verbatim: refusal.message)
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.statusFailed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var riskNote: some View {
        HStack(alignment: .top, spacing: 8) {
            IconView(.shieldAlert, size: 14)
                .foregroundStyle(KovanColor.honeyInk)
                .padding(.top, 1)
                .accessibilityHidden(true)
            Text(kv: "autopilot.rules.risk")
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KovanColor.honeyWash, in: tile)
        .overlay { tile.strokeBorder(KovanColor.honeyLine) }
        .accessibilityElement(children: .combine)
    }

    private func addCommand() {
        Task { await model.addCommand() }
    }

    // MARK: Protected paths

    private var protectedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(key: "autopilot.rules.protected")
            note("autopilot.rules.protected.builtin", color: KovanColor.inkSecondary)
            Text(verbatim: builtInList)
                .font(KovanFont.mono(11.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(KovanColor.surfaceTile, in: tile)
                .accessibilityLabel(
                    Text(verbatim: Strings.text("autopilot.rules.protected.builtin") + " " + builtInList))
            note("autopilot.rules.protected.secrets", color: KovanColor.inkSecondary)
            Text(kv: "autopilot.rules.protected.extra")
                .font(KovanFont.interface(12.5, .semibold))
                .foregroundStyle(KovanColor.inkStrong)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            if model.rules.extraProtectedPaths.isEmpty {
                note("autopilot.rules.protected.none", color: KovanColor.inkMuted)
            } else {
                VStack(spacing: 4) {
                    ForEach(model.rules.extraProtectedPaths, id: \.self) { entry in protectedRow(entry) }
                }
            }
            addPathField
        }
    }

    private var builtInList: String {
        (AutopilotRulesEditing.builtInProtectedDirectories.map { $0 + "/" }
            + AutopilotRulesEditing.builtInProtectedFileNames).joined(separator: "  ")
    }

    private func protectedRow(_ entry: String) -> some View {
        let everything = model.protectsEverything(entry)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.isEmpty ? Strings.text("autopilot.rules.protected.emptyEntry") : entry)
                    .font(KovanFont.mono(12.5))
                    .foregroundStyle(KovanColor.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if everything {
                    Text(kv: "autopilot.rules.protected.everything")
                        .font(KovanFont.interface(11.5, .medium))
                        .foregroundStyle(KovanColor.honeyInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Button {
                model.removeProtectedPath(entry)
            } label: {
                IconView(.close, size: 14)
            }
            .buttonStyle(KovanIconButtonStyle(kind: .ghost, size: .sm))
            .accessibilityLabel(Text(verbatim: Strings.format("autopilot.rules.protected.remove.a11y", entry)))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(KovanColor.surfaceTile, in: tile)
        .accessibilityElement(children: .contain)
    }

    private var addPathField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("config/secrets", text: $model.pathDraft)
                    .focused($focus, equals: .path)
                    .onSubmit { model.addProtectedPath() }
                    .modifier(FieldStyle(isInvalid: model.pathIssue != nil, isFocused: focus == .path))
                    .font(KovanFont.mono(12.5))
                    .autocorrectionDisabled()
                    .accessibilityLabel(Text(kv: "autopilot.rules.protected.field"))
                Button {
                    model.addProtectedPath()
                } label: {
                    Text(kv: "autopilot.rules.commands.add")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .md))
            }
            if let issue = model.pathIssue {
                note(issue.messageKey, color: KovanColor.statusFailed)
            }
        }
    }

    // MARK: Pieces

    private func note(_ key: String, color: Color) -> some View {
        Text(kv: key)
            .font(KovanFont.interface(11.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
