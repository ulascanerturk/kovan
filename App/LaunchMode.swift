import Foundation
import KovanCore
import KovanUI

/// How the app was started, from the environment.
struct LaunchMode {
    /// `KOVAN_DEMO=1`: show the demo workspace of the design mockup instead of opening a shell.
    var isDemo: Bool
    /// `KOVAN_SNAPSHOT=<path>`: capture the window to a PNG after a moment and exit.
    var snapshotPath: String?
    /// `KOVAN_OPEN_PALETTE=1`: open the command palette at launch, for design comparison.
    var opensPalette: Bool
    /// `KOVAN_PALETTE_QUERY=<text>`: the query the palette opens with.
    var paletteQuery: String
    /// `KOVAN_OPEN_LAUNCHER=1`: open the agent launcher at launch, for design comparison.
    var opensLauncher: Bool
    /// `KOVAN_OPEN_TERMINAL_SETTINGS=1`: open the settings of the active terminal after launch (for captures).
    var opensTerminalSettings: Bool
    /// `KOVAN_OPEN_FIND=1`: open the find bar of the tab in front after launch (for captures).
    var opensFind: Bool
    /// `KOVAN_OPEN_FILE=<path>`: open a local file in an editor tab after launch, without giving it the
    /// keyboard (for captures).
    var openFilePath: String?
    /// `KOVAN_OPEN_SETTINGS=1`: open the settings screen at launch (for captures).
    var opensSettings: Bool
    /// `KOVAN_LANGUAGE=<tr|en|system>`: pick this language once the window is up, the way the settings screen
    /// does (for captures; they also show that a change needs no restart).
    var language: AppLanguage?
    /// `KOVAN_OPEN_ACCOUNTS=<list|create|invalid|review|saved|remove|tested|local|local-lmstudio>` (`1` is
    /// `list`): open the
    /// account profiles screen in that state at launch.
    var accountsStage: AccountsPreviewStage?
    /// `KOVAN_OPEN_REMOTE_HOSTS=<1|create>`: open the remote machines screen at launch — its list, or
    /// its form (for captures). Nil leaves it closed.
    var remoteHostsCreating: Bool?
    /// `KOVAN_OPEN_AUTOPILOT_RULES=1`: open the autopilot's rules screen for the group in front at launch (for
    /// captures).
    var opensAutopilotRules: Bool
    // `KOVAN_DEMO_AUTOPILOT=1` (with `KOVAN_DEMO=1`, read in `AppDelegate`): the demo turns the autopilot on in
    // memory, pauses its second group and shows its first as waiting for the user (for captures of the sidebar's
    // marks; `KOVAN_DEMO_ATTENTION=1` also focuses the session that awaits approval).
    /// `KOVAN_OPEN_DECISIONS=1`: open the autopilot's decision log screen at launch (for captures; the demo
    /// brings a log of its own).
    var opensAutopilotDecisions: Bool
    /// `KOVAN_THEME=<dark|light|system>`: the theme of this launch, not stored (for captures).
    var theme: AppTheme?
    /// `KOVAN_PALETTE_SCOPE=<all|terminals|models|accounts|commands>`: the scope the palette opens in.
    var paletteScope: PaletteScope
    /// `KOVAN_SPLIT=<sideBySide|stacked>[,…]`: split the focused pane after launch, once per entry (for
    /// captures).
    var splits: [SplitAxis]
    /// `KOVAN_CHANGES=<1|unified|sideBySide|comments>`: open the changes of the active session in that
    /// layout after launch (for captures); `comments` is the unified layout with sample comments.
    var changesMode: ChangesViewMode?
    /// `KOVAN_CHANGES=comments`: add sample comments to the changes.
    var changesComments: Bool

    static var current: LaunchMode {
        let environment = ProcessInfo.processInfo.environment
        let path = environment["KOVAN_SNAPSHOT"].flatMap { $0.isEmpty ? nil : $0 }
        return LaunchMode(
            isDemo: environment["KOVAN_DEMO"] == "1", snapshotPath: path,
            opensPalette: environment["KOVAN_OPEN_PALETTE"] == "1",
            paletteQuery: environment["KOVAN_PALETTE_QUERY"] ?? "",
            opensLauncher: environment["KOVAN_OPEN_LAUNCHER"] == "1",
            opensTerminalSettings: environment["KOVAN_OPEN_TERMINAL_SETTINGS"] == "1",
            opensFind: environment["KOVAN_OPEN_FIND"] == "1",
            openFilePath: environment["KOVAN_OPEN_FILE"].flatMap { $0.isEmpty ? nil : $0 },
            opensSettings: environment["KOVAN_OPEN_SETTINGS"] == "1",
            language: environment["KOVAN_LANGUAGE"].flatMap(AppLanguage.init(rawValue:)),
            accountsStage: environment["KOVAN_OPEN_ACCOUNTS"].flatMap {
                $0 == "1" ? .list : AccountsPreviewStage(rawValue: $0)
            },
            remoteHostsCreating: environment["KOVAN_OPEN_REMOTE_HOSTS"].flatMap {
                $0 == "create" ? true : ($0 == "1" ? false : nil)
            },
            opensAutopilotRules: environment["KOVAN_OPEN_AUTOPILOT_RULES"] == "1",
            opensAutopilotDecisions: environment["KOVAN_OPEN_DECISIONS"] == "1",
            theme: environment["KOVAN_THEME"].flatMap(AppTheme.init(rawValue:)),
            paletteScope: environment["KOVAN_PALETTE_SCOPE"].flatMap(PaletteScope.init(rawValue:)) ?? .all,
            splits: (environment["KOVAN_SPLIT"] ?? "").split(separator: ",")
                .compactMap { SplitAxis(rawValue: $0.trimmingCharacters(in: .whitespaces)) },
            changesMode: environment["KOVAN_CHANGES"].flatMap {
                $0 == "1" || $0 == "comments" ? .unified : ChangesViewMode(rawValue: $0)
            },
            changesComments: environment["KOVAN_CHANGES"] == "comments")
    }
}
