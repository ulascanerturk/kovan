import Foundation
import KovanAgents
import KovanCore
import Observation

/// The form that creates or edits an account profile, and the steps after it.
///
/// Creating goes details → hook review → saved. Nothing is written before the user approved the hook
/// change on the review step: the directory, the Keychain entry, the hooks and the profile itself are
/// all created by ``approveAndInstall()`` or ``saveWithoutHooks()``, in that order, and undone when a
/// later one fails. The API key lives in ``apiKey`` only until the profile is saved or the form closes.
@MainActor
@Observable
public final class ProfileFormModel {
    /// Where the form is.
    public enum Step: Equatable {
        /// Entering the fields.
        case details
        /// Showing the hook change for approval.
        case review(HookInstallReport)
        /// The profile was saved.
        case saved(AccountProfile)
    }

    /// Where the account of a new profile comes from.
    public enum Source: Equatable {
        /// A new configuration directory that Kovan creates; the user signs in there or gives an API key.
        case new
        /// An account that already exists on this Mac, linked by its short code.
        case existing
        /// A model server on this Mac instead of an account (experimental, ADR-0022).
        case local
    }

    /// Whether the form creates a profile or edits one.
    public enum Mode: Equatable {
        case create
        case edit(AccountID)
        /// Installing the hooks of an existing profile again: only the hook step is shown.
        case reinstallHooks(AccountID)
    }

    /// Create or edit.
    public let mode: Mode
    /// The current step.
    public private(set) var step = Step.details
    /// The profile's display name.
    public private(set) var name = ""
    /// The badge letter, one grapheme.
    public private(set) var badgeLetter = ""
    /// The colour token.
    public private(set) var colorToken: String
    /// The agent the profile is for.
    public private(set) var agent = AgentKind.claudeCode
    /// The API key being entered; cleared when the profile is saved or the form is closed.
    public private(set) var apiKey = ""
    /// Problems with the fields, shown inline. Empty until the user tried to continue.
    public private(set) var issues: [AccountProfileIssue] = []
    /// Whether the new profile links an existing account or gets a directory of its own.
    public private(set) var source = Source.new
    /// The existing accounts that can be linked: found on this Mac and not linked to a profile yet.
    public private(set) var existingAccounts: [ExistingClaudeAccount] = []
    /// The account chosen to be linked.
    public private(set) var selectedExisting: ExistingClaudeAccount?
    /// What the user typed into the short-code field.
    public private(set) var shortCode = ""
    /// The message under the short-code field when nothing was found for it.
    public private(set) var shortCodeMessage: String?
    /// A failure of the last action, in words.
    public private(set) var errorMessage: String?
    /// Whether agents started for the profile get the `kovan` commands as tools (ADR-0030).
    public var offersKovanTools = true
    /// Whether the autopilot may approve this profile's requests by typing into the terminal (ADR-0036
    /// item 8). Off unless the user turns it on.
    public var autopilotKeystrokeApproval = false
    /// The third-party device servers agents started for the profile get as well (ADR-0032).
    public var deviceTools: Set<DeviceTool> = []

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let services: any ProfileServicing
    @ObservationIgnored private let original: AccountProfile?
    @ObservationIgnored private let accountID: AccountID
    @ObservationIgnored private var letterWasEdited = false
    @ObservationIgnored private var nameWasEdited = false
    @ObservationIgnored private var draft: AccountProfile?
    /// The fields of a local model profile: server, address and model.
    public let local: LocalServerForm

    /// Starts a form for a new profile.
    public init(app: AppModel, services: any ProfileServicing) {
        self.app = app
        self.services = services
        local = LocalServerForm(services: services)
        original = nil
        accountID = AccountID()
        mode = .create
        let used = Set(app.accounts.accounts.map(\.colorToken))
        colorToken = KovanColor.accountTokens.first { !used.contains($0) } ?? KovanColor.accountTokens[0]
        loadExistingAccounts()
        // Someone who already has accounts most likely came to link one.
        if !existingAccounts.isEmpty { source = .existing }
    }

    /// Starts at the hook step for an existing profile: shows what installing its hooks again would
    /// change — after a CLI update, or to turn deciding on the card on or off — and installs on approval.
    public init(app: AppModel, services: any ProfileServicing, reinstallingHooksOf profile: AccountProfile) {
        self.app = app
        self.services = services
        local = LocalServerForm(services: services)
        original = profile
        accountID = profile.id
        mode = .reinstallHooks(profile.id)
        offersKovanTools = profile.offersKovanTools
        autopilotKeystrokeApproval = profile.autopilotKeystrokeApproval
        deviceTools = profile.deviceTools
        name = profile.displayName
        badgeLetter = profile.badgeLetter
        colorToken = profile.colorToken
        agent = profile.agent
        draft = profile
        do {
            // The box starts as the profile is installed today: when installing with decisions in
            // Kovan would change nothing, that is how it is installed.
            let withDecisions = try services.previewHooks(for: profile, decidesApprovals: true)
            if withDecisions.isChange {
                step = .review(try services.previewHooks(for: profile, decidesApprovals: false))
            } else {
                decidesApprovals = true
                step = .review(withDecisions)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Starts a form that edits an existing profile.
    public init(app: AppModel, services: any ProfileServicing, editing profile: AccountProfile) {
        self.app = app
        self.services = services
        local = LocalServerForm(services: services)
        original = profile
        accountID = profile.id
        mode = .edit(profile.id)
        name = profile.displayName
        badgeLetter = profile.badgeLetter
        colorToken = profile.colorToken
        agent = profile.agent
        offersKovanTools = profile.offersKovanTools
        autopilotKeystrokeApproval = profile.autopilotKeystrokeApproval
        deviceTools = profile.deviceTools
        letterWasEdited = true
        local.load(from: profile)
        if profile.isLocal { local.loadModels() }
    }

    // MARK: Reading

    /// Whether the form offers the tools switch: the agents whose CLI takes an MCP server at launch.
    public var offersToolsChoice: Bool { agent == .claudeCode || agent == .codex }

    /// Whether a key is already stored for the profile being edited.
    public var hasStoredKey: Bool { !(original?.secretRefs.isEmpty ?? true) }

    /// Whether an API key can be entered: the agent has a variable for one, and the account is not an
    /// existing one (that one is signed in already).
    public var acceptsAPIKey: Bool { services.apiKeyVariable(for: agent) != nil && !isLinking && !isLocal }

    /// Whether the form offers linking an existing account at all.
    public var offersLinking: Bool { mode == .create && agent.linksExistingAccounts }

    /// Whether the new profile will link an existing account.
    public var isLinking: Bool { offersLinking && source == .existing }

    /// Whether the form offers a model server on this Mac instead of an account.
    public var offersLocal: Bool { mode == .create && agent.runsLocalModels }

    /// Whether the form asks where the account comes from at all.
    public var offersSource: Bool { offersLinking || offersLocal }

    /// Whether the profile runs against a model server on this Mac: chosen in a new profile, a fact of
    /// an existing one.
    public var isLocal: Bool {
        mode == .create ? (offersLocal && source == .local) : (original?.isLocal ?? false)
    }

    /// The inline message for the local server's address.
    public var localAddressIssue: AccountProfileIssue? { issues.first { $0 == .localServerNotLoopback } }

    /// The inline message for the local model.
    public var localModelIssue: AccountProfileIssue? { issues.first { $0 == .localModelMissing } }

    /// Whether the agent can be chosen today.
    public func isSupported(_ agent: AgentKind) -> Bool { services.supportedAgents.contains(agent) }

    /// The agents shown in the form, in order.
    public static let agents: [AgentKind] = [.claudeCode, .codex, .geminiCLI]

    /// The inline message for the name field.
    public var nameIssue: AccountProfileIssue? {
        issues.first { $0 == .emptyName || $0 == .duplicateName }
    }

    /// The inline message for the letter field.
    public var letterIssue: AccountProfileIssue? {
        issues.first {
            if case .emptyBadgeLetter = $0 { return true }
            if case .duplicateBadgeLetter = $0 { return true }
            return false
        }
    }

    // MARK: Editing

    /// Sets the name; the letter follows it until the user chose one.
    public func setName(_ text: String) {
        nameWasEdited = true
        applyName(text)
    }

    private func applyName(_ text: String) {
        name = text
        if !letterWasEdited { badgeLetter = AccountProfile.suggestedBadgeLetter(for: text) }
        revalidateIfShowing()
    }

    // MARK: Linking an existing account

    /// Chooses between linking an existing account and a new directory.
    public func setSource(_ source: Source) {
        switch source {
        case .new: guard offersSource else { return }
        case .existing: guard offersLinking else { return }
        case .local: guard offersLocal else { return }
        }
        guard source != self.source else { return }
        self.source = source
        errorMessage = nil
        issues = []
        // Choosing the local server is what asks it for its models (ADR-0022).
        if source == .local, local.listState == .idle { local.loadModels() }
    }

    /// Chooses the existing account to link; its short code suggests the name until the user typed one.
    public func selectExisting(_ account: ExistingClaudeAccount) {
        selectedExisting = account
        errorMessage = nil
        if !nameWasEdited { applyName(account.suggestedName) }
    }

    /// Sets the text of the short-code field.
    public func setShortCode(_ text: String) {
        shortCode = text
        shortCodeMessage = nil
    }

    /// Looks up the short code (or path) the user typed and selects the account it names.
    public func findShortCode() {
        let text = shortCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let account = services.resolveExistingAccount(text, agent: agent) else {
            shortCodeMessage = Strings.format("accounts.link.notFound", text)
            return
        }
        if let owner = app.accounts.accounts.first(where: { Self.sameDirectory($0.configDirectory, account.directory) })
        {
            shortCodeMessage = Strings.format("accounts.link.alreadyLinked", owner.displayName)
            return
        }
        if !existingAccounts.contains(where: { $0.id == account.id }) { existingAccounts.append(account) }
        shortCodeMessage = nil
        shortCode = ""
        selectExisting(account)
    }

    private func loadExistingAccounts() {
        let linked = app.accounts.accounts.compactMap(\.configDirectory)
        existingAccounts = services.existingAccounts(for: agent).filter { account in
            !linked.contains { Self.sameDirectory($0, account.directory) }
        }
    }

    private static func sameDirectory(_ one: URL?, _ other: URL) -> Bool {
        one?.standardizedFileURL.path == other.standardizedFileURL.path
    }

    /// Sets the badge letter: the first character, upper-cased.
    public func setBadgeLetter(_ text: String) {
        letterWasEdited = true
        badgeLetter =
            text.trimmingCharacters(in: .whitespacesAndNewlines).first
            .map { String($0).uppercased(with: Locale(identifier: "tr_TR")) } ?? ""
        revalidateIfShowing()
    }

    /// Sets the colour.
    public func setColor(_ token: String) {
        colorToken = token
    }

    /// Chooses the agent; an unsupported one is ignored.
    public func setAgent(_ kind: AgentKind) {
        guard isSupported(kind) else { return }
        let wasLocal = source == .local
        agent = kind
        selectedExisting = nil
        loadExistingAccounts()
        local.setAgent(kind)
        if wasLocal, offersLocal {
            source = .local
        } else {
            source = offersLinking && !existingAccounts.isEmpty ? .existing : .new
        }
    }

    /// Sets the API key.
    public func setAPIKey(_ text: String) {
        apiKey = text
    }

    // MARK: Steps

    /// Validates the fields and, when creating, shows the hook change for approval; when editing,
    /// saves the changes.
    public func submit() {
        errorMessage = nil
        if isLinking, selectedExisting == nil {
            errorMessage = Strings.text("accounts.link.chooseFirst")
            return
        }
        if isLocal, local.server == nil {
            // An address that is not this Mac's cannot be stored: the profile would not validate.
            issues = [.localServerNotLoopback]
            return
        }
        let profile = makeProfile()
        issues = profile.validationIssues(among: app.accounts.accounts)
        guard issues.isEmpty else { return }
        switch mode {
        case .reinstallHooks:
            break
        case .edit:
            saveEdit(profile)
        case .create:
            do {
                let report = try services.previewHooks(for: profile, decidesApprovals: decidesApprovals)
                draft = profile
                step = .review(report)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Whether approvals of this profile are decided on Kovan's card (experimental; off by default).
    /// Changing it in the review step shows the hook change again, because the change differs.
    public var decidesApprovals = false {
        didSet {
            guard decidesApprovals != oldValue, case .review = step, let draft else { return }
            do {
                step = .review(try services.previewHooks(for: draft, decidesApprovals: decidesApprovals))
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Goes back from the review step to the fields. Reinstalling has no fields to go back to.
    public func backToDetails() {
        guard case .review = step, !isReinstall else { return }
        errorMessage = nil
        step = .details
    }

    /// The user approved the hook change: creates the directory, stores the key, installs the hooks and
    /// saves the profile.
    public func approveAndInstall() {
        if case .reinstallHooks = mode {
            reinstall()
        } else {
            create(installingHooks: true)
        }
    }

    /// Installs the hooks of the existing profile again; nothing else about the profile changes.
    private func reinstall() {
        guard let profile = draft else { return }
        errorMessage = nil
        do {
            try services.installHooks(for: profile, decidesApprovals: decidesApprovals)
            step = .saved(profile)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Saves the profile without touching the CLI configuration.
    public func saveWithoutHooks() {
        guard !isReinstall else { return }
        create(installingHooks: false)
    }

    /// Whether the form only reinstalls the hooks of an existing profile.
    public var isReinstall: Bool {
        if case .reinstallHooks = mode { true } else { false }
    }

    /// Forgets the secret; called when the form closes.
    public func discardSecret() {
        apiKey = ""
    }

    // MARK: Private

    private func makeProfile() -> AccountProfile {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // A linked account keeps living in the user's own directory; a new one gets a directory of Kovan's.
        let linked = isLinking ? selectedExisting : nil
        var profile =
            original
            ?? AccountProfile(
                id: accountID, displayName: trimmed, badgeLetter: badgeLetter, colorToken: colorToken,
                provider: agent.defaultProvider, agent: agent, planLabel: linked?.emailAddress,
                configDirectory: linked?.directory ?? services.proposedDirectory(displayName: trimmed, agent: agent))
        profile.displayName = trimmed
        profile.badgeLetter = badgeLetter.first.map(String.init) ?? ""
        profile.colorToken = colorToken
        profile.offersKovanTools = offersKovanTools
        profile.autopilotKeystrokeApproval = offersToolsChoice && autopilotKeystrokeApproval
        profile.deviceTools = offersToolsChoice ? deviceTools : []
        if isLocal, let server = local.server {
            profile.provider = .local
            profile.localServer = server
            profile.defaultModelID = local.chosenModelID
            profile.planLabel = server.kind.productName
        }
        return profile
    }

    private func revalidateIfShowing() {
        guard !issues.isEmpty else { return }
        issues = makeProfile().validationIssues(among: app.accounts.accounts)
    }

    private func saveEdit(_ profile: AccountProfile) {
        var updated = profile
        do {
            if let reference = try storeKeyIfEntered(for: profile) {
                updated.secretRefs[reference.variable] = reference.ref
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        let problems = app.accounts.save(updated)
        if problems.isEmpty {
            app.forgetModels(of: updated.id)
            apiKey = ""
            step = .saved(updated)
        } else {
            issues = problems
        }
    }

    private func create(installingHooks: Bool) {
        guard var profile = draft else { return }
        errorMessage = nil
        var storedReference: KeychainRef?
        do {
            // A linked account's directory exists and is the user's: nothing is created in it here.
            if !isLinking, let directory = profile.configDirectory { try services.createDirectory(directory) }
            if let reference = try storeKeyIfEntered(for: profile) {
                profile.secretRefs[reference.variable] = reference.ref
                storedReference = reference.ref
            }
            if installingHooks { try services.installHooks(for: profile, decidesApprovals: decidesApprovals) }
        } catch {
            // Undo what was written; the directory is empty and harmless.
            if storedReference != nil { try? services.deleteSecrets(of: profile) }
            errorMessage = error.localizedDescription
            return
        }
        let problems = app.accounts.save(profile)
        guard problems.isEmpty else {
            // The fields changed under the review (another profile appeared); go back to fix them.
            if storedReference != nil { try? services.deleteSecrets(of: profile) }
            issues = problems
            step = .details
            return
        }
        apiKey = ""
        step = .saved(profile)
    }

    private func storeKeyIfEntered(for profile: AccountProfile) throws -> (variable: String, ref: KeychainRef)? {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let variable = services.apiKeyVariable(for: profile.agent) else { return nil }
        return (variable, try services.storeSecret(key, variable: variable, for: profile.id))
    }
}

extension AccountProfileIssue {
    /// The text of the issue, from the String Catalog.
    var message: String {
        switch self {
        case .emptyName: Strings.text("accounts.issue.emptyName")
        case .emptyBadgeLetter: Strings.text("accounts.issue.emptyLetter")
        case .duplicateBadgeLetter(let owner): Strings.format("accounts.issue.duplicateLetter", owner)
        case .duplicateName: Strings.text("accounts.issue.duplicateName")
        case .localServerNotLoopback: Strings.text("accounts.issue.localAddress")
        case .localModelMissing: Strings.text("accounts.issue.localModel")
        }
    }
}
