import Foundation
import KovanAgents
import KovanCore
import KovanIPC
import KovanSecurity
import KovanTerminal
import KovanUI
import os

/// Everything the app composes around agent sessions: the event bridge, the adapters, the launcher
/// and the profile directories. The stores see none of these types (ADR-0009).
@MainActor
final class AgentServices {
    let adapters = AdapterRegistry.standard
    let catalog: ModelCatalog
    let profiles: ProfileDirectories
    /// Where existing agent accounts are looked for; nil when this build must not look.
    let accountsHome: URL?
    /// The secret store behind every profile's API key; shared with the account screens.
    let secrets: any SecretStore

    private let registry = SessionRegistry()
    /// Reads model and context from each session's transcript (sdd 14.4).
    private let transcripts = TranscriptUsageReader()
    private let bridge: EventBridge
    /// The event bridge's counters, for the diagnostic bundle.
    nonisolated var bridgeDiagnostics: BridgeDiagnostics { bridge.diagnostics }
    private let launcher: AgentLauncher
    private let socketPath: String
    private let hookPath: String?
    private let cliPath: String?
    private let appVersion: String
    private let inherited: [String: String]
    /// Root process of each session's terminal, for checking that a hook really runs under it.
    private let roots = OSAllocatedUnfairLock(initialState: [SessionID: Int32]())
    /// The approval request each session's hook is waiting on, with the way to answer it.
    private let pending = PendingDecisions<PendingApproval>()
    /// `KOVAN_AUTODECIDE=allow|deny` (unbundled builds only): answers every decidable approval at once,
    /// for the end-to-end check of the decision path.
    private let autoDecision: ApprovalDecision?
    private var pump: Task<Void, Never>?
    private var control: Task<Void, Never>?

    init(locations: DataLocation, appVersion: String) {
        self.appVersion = appVersion
        inherited = ProcessInfo.processInfo.environment
        catalog = (try? ModelCatalog.bundled()) ?? ModelCatalog()
        profiles = ProfileDirectories(baseDirectory: locations.profilesDirectory)
        accountsHome = locations.accountsHome
        hookPath = locations.hookPath
        cliPath = locations.cliPath
        if locations.hookPath == nil, locations.isBundled {
            // Without the helper no session gets a bridge link, every installed hook stays silent and
            // the app cannot tell a quiet agent from a disconnected one.
            NSLog(
                "Kovan: kovan-hook is missing from Contents/Helpers; agent status, model and context will not update.")
        }
        socketPath = locations.socketURL.path
        // An unbundled development build never reads the user's Keychain.
        let secrets: any SecretStore = locations.isBundled ? KeychainSecretStore() : InMemorySecretStore()
        self.secrets = secrets
        launcher = AgentLauncher(secrets: secrets)
        let roots = roots
        switch locations.isBundled ? nil : inherited["KOVAN_AUTODECIDE"] {
        case "allow": autoDecision = .allowOnce
        case "deny": autoDecision = .deny
        default: autoDecision = nil
        }
        var configuration = EventBridgeConfiguration()
        configuration.coalescableEvents = ["PostToolUse"]
        configuration.decisionTimeout = ApprovalTiming.bridgeTimeout
        configuration.peerValidator = { peer, session in
            // An unknown peer (the hook already gone) is accepted on the token alone; a known one
            // must run under the session's terminal.
            guard peer > 0, let root = roots.withLock({ $0[session] }) else { return true }
            return peer == root || ProcessInspector.isDescendant(peer, of: root)
        }
        configuration.controlPeerValidator = { peer, session in
            // `kovan` must run under the session's terminal; a session without a known root has no caller.
            guard let root = roots.withLock({ $0[session] }) else { return false }
            return peer == root || ProcessInspector.isDescendant(peer, of: root)
        }
        bridge = EventBridge(socketURL: locations.socketURL, sessions: registry, configuration: configuration)
    }

    /// Hands the `kovan` CLI's requests to the app model, each on its own, and answers them (design §11.5).
    func startControl(for model: AppModel) {
        let requests = bridge.controlRequests
        control = Task { [weak model] in
            for await request in requests {
                Task { @MainActor [weak model] in
                    guard let model else {
                        request.responder.respond(.failed(.unavailable, message: "Kovan is closing"))
                        return
                    }
                    request.responder.respond(await model.perform(request.command, from: request.session))
                }
            }
        }
    }

    /// Starts the bridge and forwards its events to the session store through the adapters.
    func start(delivering sessions: SessionStore) async {
        do {
            try await bridge.start()
        } catch {
            NSLog("Kovan: the event bridge could not start; agent status will not update. %@", "\(error)")
            return
        }
        let adapters = adapters
        let events = bridge.events
        let pending = pending
        let autoDecision = autoDecision
        let transcripts = transcripts
        pump = Task { [weak sessions] in
            for await event in events {
                guard let adapter = adapters.adapter(for: event.raw.agent) else {
                    event.responder?.respond(.ask(reason: Self.leftToCLI))
                    continue
                }
                // Kovan's own id for every request: the payload's would be shared by every request of a turn.
                let normalized = SessionStore.receiving(adapter.normalize(event.raw))
                // A hook that waits for a decision gets one from the card when the adapter can express
                // it and the event really is an approval request; anything else is left to the CLI at
                // once instead of letting the hook wait for the bridge's timeout.
                var isDecidable = false
                if let responder = event.responder {
                    let requestID = normalized.compactMap { event -> String? in
                        if case .approvalRequested(let request) = event { request.id } else { nil }
                    }.first
                    if adapter.approvalCapability == .hookDecision, let requestID {
                        let superseded = pending.register(
                            PendingApproval(responder: responder, request: event.raw), request: requestID,
                            for: event.session)
                        // The older request goes back to the CLI's own prompt, and the card lets go
                        // of it before it shows the newer one.
                        superseded?.responder.respond(.ask(reason: Self.leftToCLI))
                        sessions?.withdrawDecisionOffer(event.session)
                        isDecidable = true
                    } else {
                        responder.respond(.ask(reason: Self.leftToCLI))
                    }
                }
                for agentEvent in normalized {
                    sessions?.apply(agentEvent, from: adapter.kind, to: event.session)
                }
                if let path = adapter.transcriptPath(in: event.raw) {
                    // Off the event loop: an approval behind this event must not wait for a file read.
                    let session = event.session
                    Task { [weak sessions] in
                        let lines = await transcripts.newLines(for: session, at: path)
                        guard !lines.isEmpty else { return }
                        for agentEvent in adapter.transcriptEvents(from: lines) {
                            sessions?.apply(agentEvent, from: adapter.kind, to: session)
                        }
                    }
                }
                if isDecidable {
                    // The automatic answer of the end-to-end check does not wait for the arming delay.
                    sessions?.approvalAwaitsDecision(
                        event.session, until: Date().addingTimeInterval(ApprovalTiming.cardWindow),
                        armedAfter: autoDecision == nil ? SessionStore.decisionArmingDelay : 0)
                    if let autoDecision { sessions?.resolveApproval(event.session, autoDecision) }
                }
            }
        }
    }

    nonisolated private static let leftToCLI = "Kovan: this approval is decided in the terminal"

    /// Answers the approval request a session's hook is waiting on with the adapter's output for the
    /// decision of the request `request`. Nothing is sent when the hook that waits is for another request.
    nonisolated func sendDecision(_ session: SessionID, _ decision: ApprovalDecision, request: String)
        -> DecisionDelivery
    {
        switch pending.take(for: session, request: request) {
        case .none: return .noWaitingHook
        case .otherRequest: return .wrongRequest
        case .taken(let waiting):
            guard let adapter = adapters.adapter(for: waiting.request.agent) else { return .noWaitingHook }
            let output = adapter.decisionOutput(for: decision, request: waiting.request)
            return waiting.responder.respond(DecisionMessage(approval: decision, stdout: output))
                ? .delivered : .noWaitingHook
        }
    }

    func stop() async {
        pump?.cancel()
        control?.cancel()
        await bridge.stop()
    }

    /// The process specification of an agent session: adapter plan, session link, login shell.
    nonisolated func agentSpec(for request: AgentLaunchRequest) throws -> SpawnSpec {
        guard let adapter = adapters.adapter(for: request.profile.agent) else { throw SessionError.agentsUnavailable }
        let plan = try adapter.launchPlan(profile: request.profile, model: request.model, resume: request.resume)
        // A worktree that is about to be created has no directory yet: the shell starts in the repository
        // and the worktree's own commands take it there (ADR-0031).
        return try launcher.spawnSpec(
            for: plan, shellPath: LoginShell.path(), baseEnvironment: environment(for: request.sessionID),
            workingDirectory: request.worktree?.repository ?? request.workingDirectory,
            preparation: request.worktree?.preparation ?? [])
    }

    /// A launch request of a local profile with the context length its server loaded the model with
    /// (ADR-0022, 2026-12-15): the model list is asked once more, right before the session starts. A
    /// server that does not answer, or does not say, leaves the request as it is.
    nonisolated func withLoadedContext(_ request: AgentLaunchRequest) async -> AgentLaunchRequest {
        guard let server = request.profile.localServer,
            let id = request.model?.id ?? request.profile.defaultModelID,
            request.model?.contextWindow == nil,
            let models = try? await LocalModelClient().models(on: server).get(),
            let window = models.first(where: { $0.id == id })?.loadedContextWindow
        else { return request }
        var resolved = request
        resolved.model = ModelRef(
            id: id, displayName: request.model?.displayName ?? id, provider: request.profile.provider,
            contextWindow: window)
        return resolved
    }

    // MARK: Side assistant

    /// Whether the agent's CLI has a mode the side assistant can use.
    nonisolated func supportsAssistant(_ agent: AgentKind) -> Bool {
        adapters.adapter(for: agent)?.hasAssistantMode ?? false
    }

    /// The process specification of one assistant turn, or nil when the CLI has no such mode. The
    /// environment carries the account like an agent tab's, but no link to the hook bridge.
    nonisolated func assistantSpec(for request: AssistantRequest) throws -> SpawnSpec? {
        guard let adapter = adapters.adapter(for: request.profile.agent),
            let plan = try adapter.assistantPlan(profile: request.profile, model: request.model, turn: request.turn)
        else { return nil }
        let environment = SessionEnvironment.make(inherited: inherited, link: nil, appVersion: appVersion)
        return try launcher.spawnSpec(
            for: plan, shellPath: LoginShell.path(), baseEnvironment: environment,
            workingDirectory: request.workingDirectory)
    }

    /// Reads the answer an agent's CLI printed for an assistant turn.
    nonisolated func assistantReply(for agent: AgentKind, from output: Data) -> AssistantReply? {
        adapters.adapter(for: agent)?.assistantReply(from: output)
    }

    /// What one line an agent's CLI printed during an assistant turn says it is doing.
    nonisolated func assistantProgress(for agent: AgentKind, fromLine line: Data) -> AssistantProgress? {
        adapters.adapter(for: agent)?.assistantProgress(fromLine: line)
    }

    // MARK: Questions to an account's CLI (ADR-0038)

    /// The query that lists the models an account's CLI offers, or nil.
    nonisolated func modelListQuery(for profile: AccountProfile) throws -> AgentQuery? {
        try adapters.adapter(for: profile.agent)?.modelListQuery(profile: profile)
    }

    /// The query that asks an account's CLI for its limits, or nil.
    nonisolated func usageQuery(for profile: AccountProfile) throws -> AgentQuery? {
        try adapters.adapter(for: profile.agent)?.usageQuery(profile: profile)
    }

    /// The process specification of a query. It has no link to the hook bridge and runs in the temporary
    /// directory: the answer is about the account, and no project's configuration belongs to it.
    nonisolated func spec(for query: AgentQuery) throws -> SpawnSpec {
        let environment = SessionEnvironment.make(inherited: inherited, link: nil, appVersion: appVersion)
        return try launcher.spawnSpec(
            for: query.plan, shellPath: LoginShell.path(), baseEnvironment: environment,
            workingDirectory: FileManager.default.temporaryDirectory)
    }

    /// The limits in what a usage query printed.
    nonisolated func usage(for agent: AgentKind, fromQuery output: Data) -> AccountUsage? {
        adapters.adapter(for: agent)?.usage(fromQuery: output)
    }

    /// The models in what that run printed.
    nonisolated func models(for agent: AgentKind, fromListing output: Data) -> [CatalogModel] {
        adapters.adapter(for: agent)?.models(fromListing: output) ?? []
    }

    /// The environment of a session's process. Every session is linked to the bridge, a plain shell
    /// too: an agent the user starts by hand in it reports through the same hooks.
    nonisolated func environment(for session: SessionID) -> [String: String] {
        var link: SessionLink?
        if let hookPath {
            let token = SessionLink.makeToken()
            registry.register(session: session, token: token)
            link = SessionLink(
                sessionID: session.raw, token: token, socketPath: socketPath, hookPath: hookPath, cliPath: cliPath)
        }
        return SessionEnvironment.make(inherited: inherited, link: link, appVersion: appVersion)
    }

    /// The card will not answer the session's waiting hook after all: it is told to leave the
    /// decision to the CLI's own prompt instead of waiting for the bridge's timeout.
    nonisolated func releaseDecision(_ session: SessionID, request: String) {
        if case .taken(let waiting) = pending.take(for: session, request: request) {
            waiting.responder.respond(.ask(reason: Self.leftToCLI))
        }
    }

    nonisolated func processStarted(_ session: SessionID, pid: Int32) {
        roots.withLock { $0[session] = pid }
    }

    nonisolated func sessionEnded(_ session: SessionID) {
        pending.takeAny(for: session)?.responder.respond(.ask(reason: Self.leftToCLI))
        registry.unregister(session)
        roots.withLock { $0[session] = nil }
        let transcripts = transcripts
        Task { await transcripts.forget(session) }
    }

    /// Creates a profile for an agent: its configuration directory and Kovan's hooks in it.
    /// Links an existing Claude account by its short code, for the development scenario: the profile
    /// uses the account's own directory, and Kovan's hooks are installed into it.
    func linkProfile(shortCode: String, colorToken: String) throws -> AccountProfile {
        guard let accountsHome, let account = ClaudeAccountDiscovery.resolve(shortCode, home: accountsHome) else {
            throw ProfileServiceError.noSuchAccount(shortCode)
        }
        let name = account.suggestedName
        let profile = AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: AccountProfile.suggestedBadgeLetter(for: name),
            colorToken: colorToken, provider: .anthropic, agent: .claudeCode, planLabel: account.emailAddress,
            configDirectory: account.directory)
        if let adapter = adapters.adapter(for: .claudeCode) {
            _ = try adapter.installHooks(into: profile, options: HookInstallOptions())
        }
        return profile
    }

    private static func provider(of agent: AgentKind) -> ProviderKind {
        switch agent {
        case .claudeCode: .anthropic
        case .codex: .openai
        case .geminiCLI: .google
        case .generic, .none: .custom
        }
    }

    func makeProfile(name: String, badgeLetter: String, colorToken: String, agent: AgentKind) throws -> AccountProfile {
        let directory = profiles.proposedDirectory(displayName: name, agent: agent)
        try profiles.create(directory)
        let profile = AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: badgeLetter, colorToken: colorToken,
            provider: Self.provider(of: agent), agent: agent, configDirectory: directory)
        if let adapter = adapters.adapter(for: agent) {
            _ = try adapter.installHooks(into: profile, options: HookInstallOptions())
        }
        return profile
    }
}

/// An approval request whose hook waits for the user's answer.
struct PendingApproval: Sendable {
    let responder: DecisionResponder
    let request: RawHookEvent
}

/// How long each party of an approval decision waits, shortest first, so that each gives up before
/// the one behind it and the CLI's own prompt is the last resort.
enum ApprovalTiming {
    /// The card offers its buttons this long.
    static let cardWindow: TimeInterval = 50
    /// After this the bridge answers `ask` by itself.
    static let bridgeTimeout: Duration = .seconds(55)
    /// The hook waits this long for an answer; the installer gives the CLI's hook timeout a few seconds more.
    static let hookWaitMilliseconds = 60_000
}
