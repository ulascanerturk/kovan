import Foundation
import KovanAgents
import KovanCore

/// Whether the side assistant can be used, and with which account.
public enum AssistantAvailability: Equatable, Sendable {
    /// The assistant works with this account.
    case available(AccountProfile)
    /// No account is chosen for the assistant (or the chosen one was removed).
    case noAccount
    /// The chosen account's CLI has no mode the assistant could use.
    case unsupported(AccountProfile)
}

/// The tab the assistant would read for its context: the one in front of the content area.
struct AssistantContextSource: Equatable {
    /// The tab.
    let tab: TabRef
    /// What kind of tab it is.
    let kind: AssistantContext.Kind
    /// Its title, or the file's name.
    let title: String
    /// Its directory (`user@host:path` over ssh) or the file's path.
    let location: String?
    /// Where a conversation opened from this tab runs.
    let directory: URL
}

/// The side assistant of the inspector (ADR-0015, "Güncelleme (2026-12-11)"): one conversation per window,
/// with an account and a model of its own, independent of the terminals; it can read the tab in front.
extension AppModel {
    // MARK: Account and model

    /// The account chosen for the assistant, if it still exists.
    public var assistantProfile: AccountProfile? {
        assistantAccountID.flatMap { accounts.account($0) }
    }

    /// Whether the assistant can be used, and with which account.
    public var assistantAvailability: AssistantAvailability {
        guard let profile = assistantProfile else { return .noAccount }
        return supportsAssistant(profile) ? .available(profile) : .unsupported(profile)
    }

    /// Whether an account's CLI has a mode the assistant can use.
    public func supportsAssistant(_ profile: AccountProfile) -> Bool {
        assistantService?.supports(profile.agent) ?? false
    }

    /// The models the assistant can use with an account: see ``models(for:)``.
    public func assistantModels(for profile: AccountProfile) -> [CatalogModel] {
        models(for: profile)
    }

    /// The models an account offers: the ones its CLI or its local model server listed, or else its
    /// provider's catalog models. A local profile has no catalog (ADR-0022): until its server listed
    /// its models, the profile's own model is the one choice.
    public func models(for profile: AccountProfile) -> [CatalogModel] {
        if let listed = assistantModelLists[profile.id] { return listed }
        guard profile.isLocal else { return modelCatalog.models(for: profile.provider) }
        return profile.defaultModelID.map {
            [CatalogModel(id: $0, display: $0, short: LocalModelListing.shortName(of: $0))]
        } ?? []
    }

    /// Asks the chosen account's CLI for its models; the menu shows the catalog until the answer is there.
    public func loadAssistantModels() {
        guard let profile = assistantProfile, supportsAssistant(profile) else { return }
        loadModels(for: profile)
    }

    /// Asks for an account's models: its CLI, or — for a local profile — the model server on this Mac.
    ///
    /// Every picker calls this as it shows its choices. A CLI's list is taken as current for an hour, and one
    /// that listed nothing is left alone for a few minutes (ADR-0038). A local server is asked once per launch
    /// by itself (a server that is down is not polled); `again` asks once more, for a picker the user opened.
    public func loadModels(for profile: AccountProfile, again: Bool = false) {
        guard let service = assistantService, !assistantModelsLoading.contains(profile.id) else { return }
        let now = sessions.dependencies.now()
        if !again, let asked = modelListsAskedAt[profile.id] {
            let isListed = assistantModelLists[profile.id] != nil
            let interval = isListed ? AccountQueryInterval.models : AccountQueryInterval.failedModels
            guard !profile.isLocal, now.timeIntervalSince(asked) >= interval else { return }
        }
        modelListsAskedAt[profile.id] = now
        assistantModelsLoading.insert(profile.id)
        Task {
            let listed = await service.models(for: profile)
            assistantModelsLoading.remove(profile.id)
            if let listed, !listed.isEmpty { assistantModelLists[profile.id] = listed }
        }
    }

    /// Forgets what an account listed; called when its profile changed (another server, another CLI).
    func forgetModels(of id: AccountID) {
        assistantModelLists[id] = nil
        modelListsAskedAt[id] = nil
    }

    /// The model chosen for the assistant, or nil for the CLI's default.
    public var assistantModel: ModelRef? {
        guard let id = assistantModelID else { return nil }
        if let profile = assistantProfile, let listed = assistantModels(for: profile).first(where: { $0.id == id }) {
            return ModelRef(id: id, displayName: listed.display, provider: profile.provider)
        }
        if let reference = modelCatalog.reference(id: id) { return reference }
        return assistantProfile.map { ModelRef(id: id, displayName: id, provider: $0.provider) }
    }

    /// Connects the assistant to an account (nil disconnects it). Another account cannot continue the
    /// CLI conversation: the next message opens a new one, and the transcript says so. A model of
    /// another provider is dropped for the CLI's default.
    public func selectAssistantAccount(_ id: AccountID?) {
        guard id != assistantAccountID else { return }
        // The authority was given with the account that was chosen then.
        stopAutopilot(.accountChanged, noticeKey: "assistant.autopilot.notice.accountChanged")
        assistantAccountID = id
        loadAssistantModels()
        let profile = assistantProfile
        if let modelID = assistantModelID, let profile,
            !assistantModels(for: profile).contains(where: { $0.id == modelID })
        {
            assistantModelID = nil
        } else if profile == nil {
            assistantModelID = nil
        }
        guard assistant.hasStarted || !assistant.messages.isEmpty || assistant.isBusy else { return }
        assistant.startNewCLIConversation()
        if let profile {
            assistant.messages.append(
                .init(role: .notice, text: Strings.format("assistant.notice.accountChanged", profile.displayName)))
        }
    }

    /// Chooses the assistant's model (nil for the CLI's default); the conversation goes on with it.
    public func selectAssistantModel(_ id: String?) {
        assistantModelID = id
    }

    // MARK: Context

    /// The tab the context switch names: the terminal or the editor in front.
    var assistantContextSource: AssistantContextSource? {
        guard let tab = frontTab else { return nil }
        switch tab {
        case .session(let id):
            guard let session = sessions.sessions[id] else { return nil }
            let directory = session.meta.workingDirectory
            if let remote = session.remoteTarget {
                let location = [remote.displayName, session.remoteDirectory].compactMap { $0 }.joined(separator: ":")
                return AssistantContextSource(
                    tab: tab, kind: .remoteTerminal, title: session.meta.title, location: location,
                    directory: directory)
            }
            return AssistantContextSource(
                tab: tab, kind: session.meta.agent == .none ? .terminal : .agentTerminal, title: session.meta.title,
                location: directory.path, directory: directory)
        case .editor(let id):
            guard let document = editors.documents[id] else { return nil }
            return AssistantContextSource(
                tab: tab, kind: .document, title: document.title, location: document.url.path,
                directory: document.url.deletingLastPathComponent())
        case .changes(let id):
            guard let session = sessions.sessions[id], changes.panes[id] != nil else { return nil }
            let directory = changes.panes[id]?.snapshot?.root ?? session.meta.workingDirectory
            return AssistantContextSource(
                tab: tab, kind: .changes, title: Strings.format("changes.tab.title", session.meta.title),
                location: directory.path, directory: directory)
        case .browser(let id):
            guard let session = sessions.sessions[id], let page = browser.pages[id] else { return nil }
            let title = page.title.isEmpty ? Strings.format("browser.tab.title", session.meta.title) : page.title
            return AssistantContextSource(
                tab: tab, kind: .browser, title: title, location: page.url?.absoluteString,
                directory: session.meta.workingDirectory)
        case .device:
            // A device's screen is pictures, shown and forgotten: the assistant gets nothing of it (ADR-0033).
            return nil
        }
    }

    /// Reads the content of a tab: the terminal's last lines, scrollback included, or the document's
    /// current text (unsaved changes too). Nil when the tab is gone or has nothing to read.
    func readAssistantContext(_ source: AssistantContextSource) async -> AssistantContext? {
        let text: String?
        switch source.tab {
        case .session(let id):
            guard let session = sessions.sessions[id] else { return nil }
            text = await session.engine.bufferText(lastLines: AssistantContext.maxLines).joined(separator: "\n")
        case .editor(let id):
            text = await editors.text(of: id)
        case .changes(let id):
            text = changes.panes[id]?.snapshot.map {
                ChangesPresentation.text(of: $0, maxLines: AssistantContext.maxLines)
            }
        case .browser(let id):
            text = await browser.text(of: id)
        case .device:
            text = nil
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return AssistantContext(kind: source.kind, title: source.title, location: source.location, text: text)
    }

    // MARK: Conversation

    /// Sends the draft to the assistant and adds the answer to the transcript.
    ///
    /// Nothing happens when the draft is empty, an answer is still awaited or the assistant is not
    /// available. The first message opens the assistant's own CLI conversation in the directory of the
    /// tab in front; later ones continue it. With the context switch on, the tab in front is read and
    /// sent along. With the autopilot on, the message becomes its instruction and every terminal is read.
    @discardableResult
    public func sendToAssistant() -> Task<Void, Never>? {
        guard case .available = assistantAvailability, assistantService != nil else { return nil }
        let conversation = assistant
        let message = conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !conversation.isBusy else { return nil }

        let plan = autopilotPlan(forUserMessage: message)
        var source = assistantIncludesContext ? assistantContextSource : nil
        // The autopilot reads the terminals itself; only a document or a diff in front still goes along.
        if plan != nil, case .session = source?.tab { source = nil }
        var read = [source?.title].compactMap { $0 }
        if plan != nil { read.append(Strings.format("assistant.autopilot.allTerminals", sessions.sessions.count)) }
        conversation.draft = ""
        conversation.messages.append(
            .init(role: .user, text: message, contextLabel: read.isEmpty ? nil : read.joined(separator: " + ")))
        return startAssistantTurn(message: message, source: source, autopilot: plan)
    }

    /// Runs one turn of the assistant: the user's message, or one the autopilot started by itself.
    /// - Parameters:
    ///   - message: what the CLI is asked.
    ///   - source: the tab whose content goes along.
    ///   - plan: what the turn reads of the terminals, when the autopilot is on.
    func startAssistantTurn(message: String, source: AssistantContextSource?, autopilot plan: AutopilotTurnPlan?)
        -> Task<Void, Never>?
    {
        guard case .available(let profile) = assistantAvailability, let service = assistantService else { return nil }
        let conversation = assistant
        if !conversation.hasStarted {
            conversation.workingDirectory =
                assistantContextSource?.directory ?? FileManager.default.homeDirectoryForCurrentUser
        }
        let directory = conversation.workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        conversation.isBusy = true
        conversation.busySince = Date()
        conversation.progress = nil
        let turn = AssistantTurn(
            conversationID: conversation.conversationID, isFirst: !conversation.hasStarted,
            readableDirectories: plan == nil ? [] : autopilotDirectories(besides: directory))
        let model = assistantModel
        let task = Task { [weak self, weak conversation] in
            var context: AssistantContext?
            if let source { context = await self?.readAssistantContext(source) }
            var brief: AutopilotBrief?
            var approvals: [SessionID: String] = [:]
            if let plan, let self { (brief, approvals) = await self.autopilotBrief(for: plan) }
            let request = AssistantRequest(
                profile: profile, model: model, turn: turn, message: message, workingDirectory: directory,
                context: context, autopilot: brief)
            guard !Task.isCancelled else { return }
            let outcome = await service.send(request) { [weak conversation] step in
                Task { @MainActor [weak conversation] in
                    guard let conversation, conversation.isBusy, conversation.conversationID == turn.conversationID
                    else { return }
                    conversation.progress = step
                }
            }
            guard let conversation, !Task.isCancelled, conversation.conversationID == turn.conversationID else {
                return
            }
            conversation.finishWaiting()
            conversation.task = nil
            guard let self else { return }
            let failed = await self.finishAssistantTurn(outcome, autopilot: plan, approvals: approvals)
            if let plan { self.autopilotTurnEnded(plan, failed: failed) }
        }
        conversation.task = task
        return task
    }

    /// Writes what came back for a turn into the transcript; for an autopilot turn the actions of the
    /// answer are run and what became of them is listed instead of the block.
    /// - Returns: whether the turn failed.
    private func finishAssistantTurn(
        _ outcome: AssistantOutcome, autopilot plan: AutopilotTurnPlan?, approvals: [SessionID: String]
    ) async -> Bool {
        let conversation = assistant
        let reply: AssistantReply
        switch outcome {
        case .reply(let answered) where !answered.isError:
            reply = answered
        case .reply(let failure):
            conversation.messages.append(.init(role: .error, text: failure.text))
            // A conversation that never got going is opened afresh by the next message.
            if !conversation.hasStarted { conversation.conversationID = AssistantConversation.newConversationID() }
            return true
        case .failed(let reason):
            conversation.messages.append(.init(role: .error, text: reason))
            if !conversation.hasStarted { conversation.conversationID = AssistantConversation.newConversationID() }
            return true
        }
        conversation.hasStarted = true
        // The CLI names the conversation to continue; it may differ from the one resumed.
        if let continued = reply.conversationID { conversation.conversationID = continued }
        guard let plan else {
            conversation.messages.append(.init(role: .assistant, text: reply.text))
            return false
        }
        // The actions are Kovan's to run; the transcript shows what became of them.
        let parsed = AutopilotReply.parse(reply.text)
        if !parsed.text.isEmpty { conversation.messages.append(.init(role: .assistant, text: parsed.text)) }
        await applyAutopilot(parsed, plan: plan, approvals: approvals)
        return false
    }

    /// Stops waiting for the answer; the CLI run is ended.
    public func cancelAssistant() {
        let conversation = assistant
        guard conversation.isBusy else { return }
        conversation.task?.cancel()
        conversation.task = nil
        conversation.finishWaiting()
        conversation.messages.append(.init(role: .error, text: Strings.text("assistant.cancelled")))
        if !conversation.hasStarted { conversation.conversationID = AssistantConversation.newConversationID() }
    }

    /// Clears the transcript; the next message opens a new conversation.
    public func resetAssistant() {
        stopAutopilot(.newConversation, noticeKey: "assistant.autopilot.notice.off")
        assistant.reset()
    }
}
