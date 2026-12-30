import KovanCore
import SwiftUI

/// The scopes of the palette (design §16.1). `⇥` cycles through them.
public enum PaletteScope: String, CaseIterable, Sendable {
    case all, terminals, files, models, accounts, commands

    /// String Catalog key of the scope's name.
    var labelKey: String { "palette.scope.\(rawValue)" }

    /// The scope after (or before) this one, wrapping around.
    func cycled(forward: Bool = true) -> PaletteScope {
        let all = PaletteScope.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + (forward ? 1 : all.count - 1)) % all.count]
    }
}

/// The kinds of result, shown as titled sections (design §16.2: `SessionItem`, `EditorItem`,
/// `ModelItem`, `AccountItem`, `CommandItem`).
public enum PaletteSection: String, CaseIterable, Sendable {
    case terminals, files, commands, models, accounts

    /// The scope that shows only this section.
    var scope: PaletteScope {
        switch self {
        case .terminals: .terminals
        case .files: .files
        case .models: .models
        case .accounts: .accounts
        case .commands: .commands
        }
    }

    /// String Catalog key of the section title.
    var titleKey: String { "palette.section.\(rawValue)" }

    /// Row height of the section, from the mockup (model rows are taller).
    var rowHeight: CGFloat { self == .models ? 46 : 42 }
}

/// What running an item does.
public enum PaletteAction: Hashable, Sendable {
    /// Focus a terminal.
    case focus(SessionID)
    /// Bring an editor tab to the front, in its group, with the keyboard.
    case openEditor(EditorID)
    /// Run an app command.
    case command(PaletteCommand)
    /// Change the model of the active tab (or of a new tab with `⌥⏎`), under an account.
    case switchModel(ModelRef, AccountID?)
    /// Open a new tab under another account.
    case switchAccount(AccountID)
}

/// The app commands of the palette. They map to the same intents the menu and shortcuts use.
public enum PaletteCommand: Hashable, Sendable {
    case newAgent
    /// Open the agent launcher with "open in a worktree" ticked (design §15.13).
    case newAgentInWorktree
    /// Remove the linked worktree the active session works in, after asking (design §15.13).
    case removeWorktree
    /// Start a simulator or an emulator in a shell tab (design §15.14).
    case startDevice(LaunchableDevice.ID)
    /// Show the device tab of a session that runs an emulator again (design §15.15).
    case showDevice(SessionID)
    /// Shut a running simulator down (design §15.16).
    case shutDownDevice(LaunchableDevice.ID)
    /// Show simulators started from Kovan in a device pane, or in their own window (ADR-0034).
    case toggleSimulatorPane
    /// Change the theme of the app (design §15.7).
    case setTheme(AppTheme)
    /// Open the window that shows a diagnostic bundle (design §23.1).
    case createDiagnostics
    /// Open the window that lists every account's limits (design §14.4).
    case openAccountLimits
    case newShellTab
    case newGroup
    /// Open the settings screen (design §15.19).
    case openSettings
    case openAccounts
    /// Open the remote machines screen (design §15.17).
    case openRemoteHosts
    /// Open a tab that connects to a remote machine profile (design §15.17).
    case connectRemoteHost(RemoteHostID)
    /// Start the active session again in its tab; with `resume` the agent continues its conversation.
    case restartSession(resume: Bool)
    /// Set the autopilot rule set of the active group (ADR-0036).
    case setAutopilotRules(AutopilotRuleSet)
    /// Open the autopilot's rules screen of the active group (F7-UI-03).
    case editAutopilotRules
    /// Open the autopilot's decision log screen (F7-CORE-02).
    case openAutopilotDecisions
    /// Turn the assistant's autopilot off at once (F7-UI-02).
    case stopAutopilot
    /// Pause the autopilot in a group.
    case pauseAutopilot(GroupID)
    /// Let the autopilot act in a paused group again.
    case resumeAutopilot(GroupID)
    /// Go to the next session that waits for the user.
    case nextWaiting
    case closeTab
    case toggleInspector
    case toggleSidebar
    /// Split the focused pane (design §15.4).
    case split(SplitAxis)
    /// Take the focused pane out of the layout; its tab stays.
    case closePane
    /// Let the focused pane fill the content area, or bring the panes back.
    case togglePaneZoom
    /// Give the focus to the next pane.
    case nextPane
    /// Show the changes of the active terminal's working tree beside it, or close them (design §15.10).
    case toggleChanges
    /// Show the browser of the active terminal beside it, or close it (design §15.12).
    case toggleBrowser
    /// Show the branches' open pull requests in the sidebar through `gh`, or stop (ADR-0024).
    case togglePullRequests
    /// Show only the sessions of one account in the sidebar and the palette, or every session (nil).
    case filterAccount(AccountID?)
    /// Jump to the n-th session in sidebar order (1-based).
    case goToTab(Int)
}

/// A coloured one-letter badge shown in a row.
struct PaletteBadge: Equatable {
    var letter: String
    var color: Color
}

/// One selectable row of the palette, with everything the row shows and the text it is found by.
struct PaletteItem: Identifiable, Equatable {
    /// Stable across rebuilds; the recency list and the selection use it.
    let id: String
    let section: PaletteSection
    let title: String
    /// The group of a terminal, the provider of a model.
    var subtitle: String?
    /// Line icon on the 28-point tile; nil when the tile shows a badge letter instead.
    var icon: KovanIcon?
    var iconTint: Color = KovanColor.ink
    /// A letter tile in the account's colour (account rows).
    var tileBadge: PaletteBadge?
    /// The account of the row, drawn as a small badge before `detail`.
    var badge: PaletteBadge?
    /// The model of a terminal, the account of a model.
    var detail: String?
    var status: SessionStatus?
    /// `⌘2`, `⌥⌘I` …
    var shortcut: String?
    let action: PaletteAction
    var accessibilityLabel: String
    /// Breaks ties: higher first (terminals of the active group come before the others).
    var contextRank = 0
    /// The texts the query is matched against, best field first.
    let fields: [PaletteField]
    let subtitleStart: Int

    init(
        id: String, section: PaletteSection, title: String, subtitle: String? = nil, keywords: [String] = [],
        action: PaletteAction, accessibilityLabel: String? = nil
    ) {
        self.id = id
        self.section = section
        self.title = title
        self.subtitle = subtitle
        self.action = action
        self.accessibilityLabel = accessibilityLabel ?? title
        subtitleStart = title.count + 1
        var fields = [PaletteField(text: PaletteText(title), penalty: 0, isHighlighted: true)]
        if let subtitle {
            fields.append(
                PaletteField(
                    text: PaletteText(title + " " + subtitle), penalty: PaletteField.subtitlePenalty,
                    isHighlighted: true))
        }
        if !keywords.isEmpty {
            fields.append(
                PaletteField(
                    text: PaletteText(keywords.joined(separator: " ")), penalty: PaletteField.keywordPenalty,
                    isHighlighted: false))
        }
        self.fields = fields
    }

    /// How well the query matches the item, with the matched characters of the title and subtitle.
    ///
    /// The title is matched first; the title with the group next, and the keywords (model and account
    /// names) last, each at a lower rank, so a scattered match in a long keyword text never outranks a
    /// match in the title.
    func match(_ query: PaletteQuery) -> ItemMatch? {
        var best: ItemMatch?
        for field in fields {
            guard let match = PaletteMatcher.match(query, in: field.text) else { continue }
            let score = match.score - field.penalty
            guard score > (best?.score ?? .min) else { continue }
            var result = ItemMatch(score: score)
            if field.isHighlighted {
                // The field is the title, or the title, a space and the subtitle.
                for range in match.ranges {
                    if range.upperBound <= title.count {
                        result.title.append(range)
                    } else if range.lowerBound >= subtitleStart {
                        result.subtitle.append((range.lowerBound - subtitleStart)..<(range.upperBound - subtitleStart))
                    }
                }
            }
            best = result
        }
        return best
    }
}

/// The outcome of matching a query against an item.
struct ItemMatch: Equatable {
    var score: Int
    /// Matched character ranges of the title.
    var title: [Range<Int>] = []
    /// Matched character ranges of the subtitle.
    var subtitle: [Range<Int>] = []
}

/// A source of palette items. Later packages (model catalog, account switching) add a source for
/// their section; the model and the view do not change.
@MainActor
protocol PaletteItemSource {
    /// The section the source feeds; a scope is available when some source feeds its section.
    var section: PaletteSection { get }

    /// The current items, in their natural order.
    func items() -> [PaletteItem]
}

/// Fixed sizes inside the result list, from the mockup; the list height is computed from them.
enum PaletteLayout {
    static let rowSpacing: CGFloat = 2
    static let listPadding: CGFloat = 8
    static let headerTextHeight: CGFloat = 14
    static let firstHeaderTopPadding: CGFloat = 8
    static let headerTopPadding: CGFloat = 12
    static let headerBottomPadding: CGFloat = 4
}

/// One searchable text of an item and the rank it loses for being a weaker field.
struct PaletteField: Equatable {
    /// Penalty of a match that needs the group name too.
    static let subtitlePenalty = 20
    /// Penalty of a match in the keywords only.
    static let keywordPenalty = 60

    let text: PaletteText
    let penalty: Int
    /// Whether matches in this field are marked in the row (the keywords are not shown).
    let isHighlighted: Bool
}
