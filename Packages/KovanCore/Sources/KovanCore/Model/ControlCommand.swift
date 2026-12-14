/// A command a process inside a session sends through the `kovan` CLI (design §11.5, ADR-0025).
///
/// Every command acts for the session that sent it; none names another session.
public enum ControlCommand: Sendable, Equatable {
    /// Opens a shell or an agent tab in the caller's group.
    case newTab(NewTabRequest)
    /// Posts a system notification on the caller's behalf.
    case notify(title: String?, body: String)
    /// Chooses the caller's purpose, or returns it to automatic classification (nil).
    case purpose(Purpose?)
    /// Confirms the link and describes the caller's session.
    case status
    /// Opens, reads or drives the browser tab of the caller's session (ADR-0029).
    case browser(BrowserAction)

    /// The wire name of the command.
    public var name: String {
        switch self {
        case .newTab: "new"
        case .notify: "notify"
        case .purpose: "purpose"
        case .status: "status"
        case .browser: "browser"
        }
    }
}

/// What `kovan browser` asks for (design §11.5, ADR-0029). Every action works on the browser tab of the
/// caller's session; none names another session or runs a script of the caller's.
public enum BrowserAction: Sendable, Equatable {
    /// Shows the tab beside the caller's terminal and loads a page of this Mac: a port or an address as
    /// the address field takes it; nil keeps the page that is open, or loads the session's first port.
    case open(address: String?)
    /// Reads the page as a tree of roles, names and states; interactive elements get a reference.
    case snapshot
    /// Clicks the element a snapshot named.
    case click(ref: String)
    /// Fills a text field, a select or an editable region; `submit` sends the element's form afterwards.
    case fill(ref: String, text: String, submit: Bool)
    /// Waits until the condition holds, for at most `timeout` seconds.
    case wait(BrowserWaitCondition, timeout: Double)
    /// Closes the tab.
    case close

    /// How long `wait` waits when no timeout is given, in seconds.
    public static let defaultWait = 5.0
    /// The longest `wait`, in seconds; the bridge answers `timeout` by itself after ten.
    public static let maximumWait = 8.0
    /// The most characters `fill` takes.
    public static let maximumText = 10_000

    /// The wire name of the action.
    public var name: String {
        switch self {
        case .open: "open"
        case .snapshot: "snapshot"
        case .click: "click"
        case .fill: "fill"
        case .wait: "wait"
        case .close: "close"
        }
    }

    /// Whether a text is a reference as a snapshot writes them: `e` and up to six digits.
    public static func isReference(_ text: String) -> Bool {
        guard text.first == "e", (2...7).contains(text.count) else { return false }
        return text.dropFirst().allSatisfy { $0.isASCII && $0.isNumber }
    }
}

/// What `kovan browser wait` waits for.
public enum BrowserWaitCondition: Sendable, Equatable {
    /// The page finished loading.
    case loaded
    /// The page shows the text.
    case text(String)
    /// The page no longer shows the text.
    case gone(String)
    /// The page's address contains the text.
    case url(String)
}

/// Where a new tab opens next to the caller.
public enum SplitDirection: String, Sendable, Equatable, CaseIterable {
    /// A pane to the right of the caller's pane.
    case right
    /// A pane below the caller's pane.
    case down
}

/// What `kovan new` asks for.
public struct NewTabRequest: Sendable, Equatable {
    /// An account profile's display name (or its identifier); nil opens a shell tab.
    public var profile: String?
    /// A model identifier or the short name the palette shows; only with a profile.
    public var model: String?
    /// A pane beside the caller instead of a plain tab.
    public var split: SplitDirection?
    /// The new tab's directory; the caller's directory when nil.
    public var workingDirectory: String?
    /// Never brings the new tab to the front.
    public var background: Bool

    /// Creates a request.
    public init(
        profile: String? = nil, model: String? = nil, split: SplitDirection? = nil, workingDirectory: String? = nil,
        background: Bool = false
    ) {
        self.profile = profile
        self.model = model
        self.split = split
        self.workingDirectory = workingDirectory
        self.background = background
    }
}

/// A value of a command's arguments or of its result: text or a flag.
public enum ControlValue: Sendable, Equatable {
    /// A string.
    case text(String)
    /// A boolean.
    case flag(Bool)

    /// The string, when the value is one.
    public var text: String? {
        if case .text(let value) = self { return value }
        return nil
    }

    /// The boolean, when the value is one.
    public var flag: Bool? {
        if case .flag(let value) = self { return value }
        return nil
    }
}

/// Why a command was not carried out (design §11.5).
public enum ControlError: String, Sendable, Equatable, CaseIterable {
    /// Missing or wrong arguments.
    case badRequest
    /// The command is not known.
    case unknownCommand
    /// The session, its token or the calling process could not be verified.
    case unauthorized
    /// Too many commands of this kind in a short time.
    case rateLimited
    /// No account profile has that name.
    case noSuchProfile
    /// More than one account profile has that name.
    case ambiguousProfile
    /// The model is not known for the profile.
    case noSuchModel
    /// The directory does not exist.
    case noSuchDirectory
    /// The app cannot carry out the command now.
    case unavailable
    /// The caller's session has no browser tab, or the tab has no page.
    case noBrowser
    /// The reference names no element of the page as it is now; a new snapshot gives new ones.
    case noSuchElement
    /// The app did not answer in time.
    case timeout
}

/// How a command ended.
public enum ControlOutcome: Sendable, Equatable {
    /// Carried out; the values describe the result.
    case done([String: ControlValue])
    /// Not carried out.
    case failed(ControlError, message: String)
}
