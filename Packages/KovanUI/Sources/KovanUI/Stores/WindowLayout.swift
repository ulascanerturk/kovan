import Foundation
import KovanCore

/// The tabs of the inspector.
public enum InspectorTab: String, CaseIterable, Sendable {
    /// Session details, context window and the side assistant.
    case session
    /// The file explorer of the terminal's working directory.
    case explorer
}

/// The window state `WorkspaceRecord` has no field for.
public struct WindowPreferences: Equatable, Sendable {
    /// Width of the inspector in points.
    public var inspectorWidth: Double
    /// The inspector tab shown last.
    public var inspectorTab: InspectorTab
    /// Whether the sidebar is shown. The inspector's visibility lives in the workspace record.
    public var sidebarVisible: Bool
    /// The account the side assistant runs under.
    public var assistantAccountID: AccountID?
    /// The side assistant's model, or nil for the CLI's default.
    public var assistantModelID: String?
    /// Whether the side assistant reads the tab in front.
    public var assistantIncludesContext: Bool
    /// Whether the sidebar shows open pull requests through `gh` (ADR-0024); off unless turned on.
    public var showsPullRequests: Bool
    /// The account the sidebar is filtered by (design §15.2).
    public var accountFilterID: AccountID?
    /// Whether an iOS simulator started from Kovan shows in a device pane (ADR-0034); experimental, off
    /// unless turned on.
    public var showsSimulatorPane: Bool
    /// Whether the autopilot's decisions are written to the decision log (ADR-0036 item 11); off unless turned on.
    public var keepsAutopilotDecisions: Bool
    /// The theme the user picked (design §15.7); dark unless changed.
    public var theme: AppTheme
    /// The language the user picked (design §15.19); the one of macOS unless changed.
    public var language: AppLanguage

    /// Creates the preferences.
    public init(
        inspectorWidth: Double, inspectorTab: InspectorTab = .session, sidebarVisible: Bool = true,
        assistantAccountID: AccountID? = nil, assistantModelID: String? = nil, assistantIncludesContext: Bool = true,
        showsPullRequests: Bool = false, accountFilterID: AccountID? = nil, showsSimulatorPane: Bool = false,
        keepsAutopilotDecisions: Bool = false, theme: AppTheme = .dark,
        language: AppLanguage = .system
    ) {
        self.inspectorWidth = inspectorWidth
        self.inspectorTab = inspectorTab
        self.sidebarVisible = sidebarVisible
        self.assistantAccountID = assistantAccountID
        self.assistantModelID = assistantModelID
        self.assistantIncludesContext = assistantIncludesContext
        self.showsPullRequests = showsPullRequests
        self.accountFilterID = accountFilterID
        self.showsSimulatorPane = showsSimulatorPane
        self.keepsAutopilotDecisions = keepsAutopilotDecisions
        self.theme = theme
        self.language = language
    }
}

/// Where ``WindowPreferences`` are kept between launches; `App/` injects a file in the data directory,
/// tests an in-memory fake.
@MainActor
public protocol WindowPreferencesStoring: AnyObject {
    /// The stored preferences, or nil when nothing was stored yet.
    func load() -> WindowPreferences?
    /// Stores the preferences.
    func save(_ preferences: WindowPreferences)
}

/// ``WindowPreferencesStoring`` over a small JSON file.
///
/// The file lives in Kovan's data directory, next to the database: a development build with a
/// temporary data directory leaves nothing behind in the user's preferences.
@MainActor
public final class FileWindowPreferences: WindowPreferencesStoring {
    private let fileURL: URL

    /// Creates the store.
    /// - Parameter fileURL: the file to read and write; its directory is created when needed.
    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The stored preferences, or nil when nothing was stored yet or the file cannot be read.
    public func load() -> WindowPreferences? {
        guard let data = try? Data(contentsOf: fileURL),
            let stored = try? JSONDecoder().decode(Stored.self, from: data)
        else { return nil }
        return WindowPreferences(
            inspectorWidth: stored.inspectorWidth.flatMap { $0 > 0 ? $0 : nil } ?? Double(KovanMetrics.inspectorWidth),
            inspectorTab: stored.inspectorTab.flatMap(InspectorTab.init(rawValue:)) ?? .session,
            sidebarVisible: stored.sidebarVisible ?? true,
            assistantAccountID: stored.assistantAccount.flatMap(UUID.init(uuidString:)).map(AccountID.init(raw:)),
            assistantModelID: stored.assistantModel,
            assistantIncludesContext: stored.assistantContext ?? true,
            showsPullRequests: stored.pullRequests ?? false,
            accountFilterID: stored.accountFilter.flatMap(UUID.init(uuidString:)).map(AccountID.init(raw:)),
            showsSimulatorPane: stored.simulatorPane ?? false,
            keepsAutopilotDecisions: stored.autopilotDecisions ?? false,
            theme: stored.theme.flatMap(AppTheme.init(rawValue:)) ?? .dark,
            language: stored.language.flatMap(AppLanguage.init(rawValue:)) ?? .system)
    }

    /// Stores the preferences. A failure is ignored: the window state is a convenience.
    public func save(_ preferences: WindowPreferences) {
        let stored = Stored(
            inspectorWidth: preferences.inspectorWidth, inspectorTab: preferences.inspectorTab.rawValue,
            sidebarVisible: preferences.sidebarVisible,
            assistantAccount: preferences.assistantAccountID?.raw.uuidString,
            assistantModel: preferences.assistantModelID,
            assistantContext: preferences.assistantIncludesContext, pullRequests: preferences.showsPullRequests,
            accountFilter: preferences.accountFilterID?.raw.uuidString,
            simulatorPane: preferences.showsSimulatorPane, autopilotDecisions: preferences.keepsAutopilotDecisions,
            theme: preferences.theme.rawValue, language: preferences.language.rawValue)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Keys an older version wrote (the composer's visibility) are ignored.
    private struct Stored: Codable {
        var inspectorWidth: Double?
        /// Absent in files of versions before the explorer; an unknown value falls back to the session tab.
        var inspectorTab: String?
        /// Absent in files of versions before the panel toggles: the sidebar is shown.
        var sidebarVisible: Bool?
        /// The assistant's choices; absent in files of versions before the independent assistant.
        var assistantAccount: String?
        var assistantModel: String?
        var assistantContext: Bool?
        /// Absent in files of versions before the sidebar context: pull requests are not shown.
        var pullRequests: Bool?
        /// Absent in files of versions before the filter was kept: no filter.
        var accountFilter: String?
        /// Absent in files of versions before the simulator pane: simulators open in their own window.
        var simulatorPane: Bool?
        /// Absent in files of versions before the decision log: nothing is recorded.
        var autopilotDecisions: Bool?
        /// Absent in files of versions before the light theme; an unknown value falls back to dark.
        var theme: String?
        /// Absent in files of versions before the settings screen; an unknown value follows macOS.
        var language: String?
    }
}

/// The widths of the resizable panes and the debounced writing of the window state.
///
/// A divider drag reports a new width for every frame; ``setWidths(sidebar:inspector:)`` only schedules
/// one write for when the widths stop changing.
@MainActor
public final class WindowLayout {
    /// Sidebar width in points.
    public private(set) var sidebarWidth = Double(KovanMetrics.sidebarWidth)
    /// Inspector width in points.
    public private(set) var inspectorWidth = Double(KovanMetrics.inspectorWidth)
    /// Where composer and inspector width are kept; nil keeps them in memory only.
    public var preferences: (any WindowPreferencesStoring)?
    /// How long the widths must stay unchanged before they are written.
    public var saveDelay: Duration = .milliseconds(400)
    /// Called after a restore has set the values; the window controller applies them to the split view.
    public var onRestored: (@MainActor () -> Void)?

    var isRestoring = false
    var onSave: (@MainActor () -> Void)?
    private var pendingSave: Task<Void, Never>?

    /// Creates the layout with the design's default widths.
    public init() {}

    /// Takes the widths a drag or a restore produced. Values outside the pane limits and unchanged ones
    /// are ignored.
    public func setWidths(sidebar: Double? = nil, inspector: Double? = nil) {
        var changed = false
        if let sidebar, Self.sidebarRange.contains(sidebar), abs(sidebar - sidebarWidth) >= 0.5 {
            sidebarWidth = sidebar
            changed = true
        }
        if let inspector, Self.inspectorRange.contains(inspector), abs(inspector - inspectorWidth) >= 0.5 {
            inspectorWidth = inspector
            changed = true
        }
        if changed { scheduleSave() }
    }

    /// Replaces the widths with restored values, clamped to the pane limits, without scheduling a write.
    func restore(sidebar: Double, inspector: Double?) {
        sidebarWidth = min(max(sidebar, Self.sidebarRange.lowerBound), Self.sidebarRange.upperBound)
        if let inspector {
            inspectorWidth = min(max(inspector, Self.inspectorRange.lowerBound), Self.inspectorRange.upperBound)
        }
    }

    /// Schedules a write after ``saveDelay``; a newer change moves it back.
    func scheduleSave() {
        guard !isRestoring else { return }
        pendingSave?.cancel()
        let delay = saveDelay
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.pendingSave = nil
            self?.onSave?()
        }
    }

    /// Writes a pending change now (at quit, and in tests).
    public func flush() {
        guard pendingSave != nil else { return }
        pendingSave?.cancel()
        pendingSave = nil
        onSave?()
    }

    static let sidebarRange = Double(KovanMetrics.sidebarMinWidth)...Double(KovanMetrics.sidebarMaxWidth)
    static let inspectorRange = Double(KovanMetrics.inspectorMinWidth)...Double(KovanMetrics.inspectorMaxWidth)
}
