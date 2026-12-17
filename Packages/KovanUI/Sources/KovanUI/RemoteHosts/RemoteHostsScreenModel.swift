import Foundation
import KovanCore
import Observation

/// The fields of the remote machine form, as the user types them.
@MainActor
@Observable
public final class RemoteHostFormModel {
    /// The profile being edited; nil for a new one.
    public let editing: RemoteHost?
    /// The display name.
    public var name: String
    /// The machine: a host name, an address or a `Host` alias.
    public var host: String
    /// The user; empty leaves it to ssh.
    public var user: String
    /// The port as typed; empty leaves it to ssh.
    public var port: String
    /// The path of the key file; empty leaves the choice to ssh.
    public var identityFile: String
    /// The directory the remote shell starts in; empty is the login directory.
    public var startDirectory: String
    /// The command run instead of a plain remote shell; empty is a shell.
    public var startCommand: String
    /// Whether the machine's tab connects when Kovan starts.
    public var connectsAtLaunch: Bool
    /// Whether a failed or dropped connection is tried again.
    public var reconnects: Bool
    /// The problems the last attempt to save found.
    public private(set) var issues: [RemoteHostIssue] = []

    init(editing: RemoteHost? = nil, host: String = "") {
        self.editing = editing
        name = editing?.displayName ?? host
        self.host = editing?.host ?? host
        user = editing?.user ?? ""
        port = editing?.port.map(String.init) ?? ""
        identityFile = editing?.identityFile ?? ""
        startDirectory = editing?.startDirectory ?? ""
        startCommand = editing?.startCommand ?? ""
        connectsAtLaunch = editing?.connectsAtLaunch ?? false
        reconnects = editing?.reconnects ?? false
    }

    /// The profile the fields describe. A port that is not a number becomes one no profile can have,
    /// so that the validation reports it.
    public var draft: RemoteHost {
        let typedPort = port.trimmingCharacters(in: .whitespaces)
        return RemoteHost(
            id: editing?.id ?? RemoteHostID(),
            displayName: name,
            host: host,
            user: user,
            port: typedPort.isEmpty ? nil : (Int(typedPort) ?? -1),
            identityFile: identityFile,
            startDirectory: startDirectory,
            startCommand: startCommand,
            connectsAtLaunch: connectsAtLaunch,
            reconnects: reconnects,
            sortIndex: editing?.sortIndex ?? 0
        )
    }

    /// Whether a problem of the last save attempt concerns one of these.
    public func has(_ issue: RemoteHostIssue...) -> Bool {
        issues.contains { issue.contains($0) }
    }

    func setIssues(_ issues: [RemoteHostIssue]) {
        self.issues = issues
    }
}

/// State and intents of the remote machines screen (design §15.17): the list, the form, the removal
/// confirmation and the names offered from the user's ssh configuration.
@MainActor
@Observable
public final class RemoteHostsScreenModel: OverlayKeyHandling {
    /// The open create / edit form, if any.
    public private(set) var form: RemoteHostFormModel?
    /// The profile whose removal waits for confirmation, if any.
    public private(set) var removal: RemoteHost?
    /// The `Host` names of the user's ssh configuration, as read when the screen opened.
    public private(set) var configHosts: [String] = []

    /// Closes the screen; set by whoever presents it.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let readConfigHosts: @Sendable () async -> [String]

    /// Creates the screen model.
    /// - Parameter configHosts: reads the `Host` names of the user's ssh configuration; the app gives
    ///   the reader, and a build that must not touch the user's files gives none.
    public init(app: AppModel, configHosts: @escaping @Sendable () async -> [String] = { [] }) {
        self.app = app
        readConfigHosts = configHosts
    }

    /// The profiles in display order.
    public var hosts: [RemoteHost] { app.remoteHosts.hosts }

    /// The names of the ssh configuration no profile connects to yet.
    public var suggestions: [String] {
        let taken = Set(hosts.map(\.host))
        return configHosts.filter { !taken.contains($0) }
    }

    /// The number of open tabs of a profile, for the removal warning.
    public func openSessionCount(of host: RemoteHost) -> Int {
        app.sessions.sessions(of: host.id).count
    }

    // MARK: Opening

    /// Shows the list, or the create form straight away, and reads the ssh configuration's names.
    @discardableResult
    public func present(creating: Bool = false) -> Task<Void, Never> {
        form = creating ? RemoteHostFormModel() : nil
        removal = nil
        let read = readConfigHosts
        return Task { configHosts = await read() }
    }

    /// Opens the form for a new profile.
    public func beginCreate() {
        form = RemoteHostFormModel()
    }

    /// Opens the form for an existing profile.
    public func beginEdit(_ host: RemoteHost) {
        form = RemoteHostFormModel(editing: host)
    }

    /// Closes the form and shows the list.
    public func closeForm() {
        form = nil
    }

    /// Saves the form's profile. The form stays, with its problems, when it cannot be saved.
    @discardableResult
    public func saveForm() -> Bool {
        guard let form else { return false }
        let issues = app.remoteHosts.save(form.draft)
        form.setIssues(issues)
        guard issues.isEmpty else { return false }
        self.form = nil
        return true
    }

    /// Makes a profile of a name of the ssh configuration: the name is the machine, every setting
    /// stays in the configuration. A name another profile already has as its display name gets the
    /// form instead, so the user can choose one.
    public func addSuggestion(_ name: String) {
        let issues = app.remoteHosts.save(RemoteHost(displayName: name, host: name))
        guard !issues.isEmpty else { return }
        let form = RemoteHostFormModel(host: name)
        form.setIssues(issues)
        self.form = form
    }

    // MARK: Connecting

    /// Opens a tab that connects to a profile's machine and closes the screen.
    @discardableResult
    public func connect(_ host: RemoteHost) -> Task<Void, Never> {
        dismiss()
        return app.connect(to: host)
    }

    // MARK: Removal

    /// Asks for confirmation to remove a profile.
    public func beginRemove(_ host: RemoteHost) {
        form = nil
        removal = host
    }

    /// Drops the removal without doing anything.
    public func cancelRemoval() {
        removal = nil
    }

    /// Removes the profile. Its open tabs stay; they can no longer connect again.
    public func confirmRemoval() {
        guard let removal else { return }
        app.remoteHosts.remove(removal.id)
        self.removal = nil
    }

    // MARK: Keys

    /// Handles a key; see ``OverlayKeyHandling``. `esc` steps back: confirmation or form → list → closed.
    public func handleKey(_ key: OverlayKey) -> Bool {
        guard key == .escape else { return false }
        if removal != nil {
            cancelRemoval()
        } else if form != nil {
            closeForm()
        } else {
            dismiss()
        }
        return true
    }

    /// Closes the screen.
    public func dismiss() {
        form = nil
        removal = nil
        onDismiss?()
    }
}

extension RemoteHostIssue {
    /// String Catalog key of the sentence that tells the user what to change.
    var messageKey: String {
        switch self {
        case .emptyName: "remoteHosts.issue.emptyName"
        case .duplicateName: "remoteHosts.issue.duplicateName"
        case .emptyHost: "remoteHosts.issue.emptyHost"
        case .invalidHost: "remoteHosts.issue.invalidHost"
        case .invalidUser: "remoteHosts.issue.invalidUser"
        case .invalidPort: "remoteHosts.issue.invalidPort"
        case .invalidIdentityFile: "remoteHosts.issue.invalidIdentityFile"
        case .invalidStartDirectory: "remoteHosts.issue.invalidStartDirectory"
        case .invalidStartCommand: "remoteHosts.issue.invalidStartCommand"
        }
    }
}
