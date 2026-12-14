import Foundation
import KovanAgents
import KovanCore
import Testing
import os

@testable import KovanUI

/// An assistant service that answers from a queue and records what it was asked.
final class FakeAssistantService: AssistantServicing {
    private struct State {
        var requests: [AssistantRequest] = []
        var outcomes: [AssistantOutcome] = []
        var waiters: [CheckedContinuation<Void, Never>] = []
        var holds = false
        var steps: [AssistantProgress] = []
        var models: [AgentKind: [CatalogModel]] = [:]
        var modelRequests = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var requests: [AssistantRequest] { state.withLock { $0.requests } }

    /// The answers to give, in order; after them a plain "ok".
    func queue(_ outcomes: AssistantOutcome...) {
        state.withLock { $0.outcomes.append(contentsOf: outcomes) }
    }

    /// What every turn reports while it works.
    func report(_ steps: AssistantProgress...) { state.withLock { $0.steps = steps } }

    /// The models the CLI of an agent lists.
    func list(_ models: [CatalogModel], for agent: AgentKind) { state.withLock { $0.models[agent] = models } }

    var modelRequests: Int { state.withLock { $0.modelRequests } }

    func models(for profile: AccountProfile) async -> [CatalogModel]? {
        state.withLock { state in
            state.modelRequests += 1
            return state.models[profile.agent]
        }
    }

    /// Makes every answer wait until ``release()``.
    func hold() { state.withLock { $0.holds = true } }

    func release() {
        let waiters = state.withLock { state in
            state.holds = false
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.resume() }
    }

    func supports(_ agent: AgentKind) -> Bool { agent == .claudeCode }

    func send(_ request: AssistantRequest, progress: @escaping @Sendable (AssistantProgress) -> Void) async
        -> AssistantOutcome
    {
        let (holds, steps) = state.withLock { state in
            state.requests.append(request)
            return (state.holds, state.steps)
        }
        for step in steps { progress(step) }
        if holds {
            await withCheckedContinuation { continuation in
                let resumeNow = state.withLock { state in
                    if state.holds {
                        state.waiters.append(continuation)
                        return false
                    }
                    return true
                }
                if resumeNow { continuation.resume() }
            }
        }
        return state.withLock { state in
            state.outcomes.isEmpty ? .reply(AssistantReply(text: "ok")) : state.outcomes.removeFirst()
        }
    }
}

@Suite("Side assistant", .timeLimit(.minutes(1)))
@MainActor
struct AssistantTests {
    private let home = FileManager.default.temporaryDirectory
    private let opus = ModelRef(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic)
    private let service = FakeAssistantService()
    private let fixture = StoreFixture()

    init() {
        fixture.model.assistantService = service
        fixture.model.modelCatalog = ModelCatalog([
            .anthropic: [
                CatalogModel(id: "claude-opus-5-5", display: "Claude Opus 5.5", short: "Opus 5.5"),
                CatalogModel(id: "claude-sonnet-5-5", display: "Claude Sonnet 5.5", short: "Sonnet 5.5"),
            ],
            .openai: [CatalogModel(id: "gpt-5.5", display: "GPT-5.5", short: "GPT-5.5")],
        ])
    }

    private var model: AppModel { fixture.model }

    private func profile(_ name: String = "Work", agent: AgentKind = .claudeCode) -> AccountProfile {
        let profile = AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: String(name.prefix(1)), colorToken: "teal",
            provider: agent == .claudeCode ? .anthropic : .openai, agent: agent,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/\(name)"))
        model.accounts.save(profile)
        // The store may give the profile a colour of its own.
        return model.accounts.account(profile.id) ?? profile
    }

    private var group: GroupID {
        model.workspace.groups.first?.id ?? model.workspace.createGroup(name: "g")
    }

    private func shell(in directory: URL? = nil, buffer: [String] = []) async throws -> SessionID {
        let id = try await model.sessions.openShell(in: group, cwd: directory ?? home)
        (model.sessions.sessions[id]?.engine as? FakeEngine)?.setBuffer(buffer)
        model.sessions.focus(id)
        return id
    }

    private func ask(_ text: String) async {
        model.assistant.draft = text
        await model.sendToAssistant()?.value
    }

    private var transcript: [String] {
        model.assistant.messages.map { message in
            switch message.role {
            case .user: "U:" + message.text
            case .assistant: "A:" + message.text
            case .error: "E:" + message.text
            case .notice: "N:" + message.text
            case .action: "K:" + message.text
            }
        }
    }

    @Test("the assistant needs an account chosen for it, whose CLI has an assistant mode")
    func availability() {
        #expect(model.assistantAvailability == .noAccount)

        let work = profile()
        model.selectAssistantAccount(work.id)
        #expect(model.assistantAvailability == .available(work))

        let team = profile("Team", agent: .codex)
        model.selectAssistantAccount(team.id)
        #expect(model.assistantAvailability == .unsupported(team), "the fake service only runs Claude Code")

        model.selectAssistantAccount(work.id)
        model.assistantService = nil
        #expect(model.assistantAvailability == .unsupported(work))
    }

    @Test("the first message runs with the assistant's account and model, in the directory of the tab in front")
    func firstMessage() async throws {
        let work = profile()
        model.selectAssistantAccount(work.id)
        model.selectAssistantModel("claude-opus-5-5")
        let project = home.appendingPathComponent("proje")
        _ = try await shell(in: project)
        service.queue(.reply(AssistantReply(text: "Merhaba!", conversationID: "cli-1")))
        let opened = model.assistant.conversationID

        await ask("  bu proje ne yapıyor?  ")

        let request = try #require(service.requests.first)
        #expect(request.profile == work)
        #expect(request.model == opus)
        #expect(request.message == "bu proje ne yapıyor?")
        #expect(request.workingDirectory == project)
        #expect(request.turn == AssistantTurn(conversationID: opened, isFirst: true))
        #expect(UUID(uuidString: opened) != nil, "the CLI wants a UUID")
        #expect(transcript == ["U:bu proje ne yapıyor?", "A:Merhaba!"])
        #expect(model.assistant.draft.isEmpty)
        #expect(!model.assistant.isBusy)
    }

    @Test("switching tabs and groups keeps the conversation, its directory and its model")
    func independentOfTabs() async throws {
        model.selectAssistantAccount(profile().id)
        let first = home.appendingPathComponent("bir")
        _ = try await shell(in: first)
        service.queue(.reply(AssistantReply(text: "bir", conversationID: "cli-1")))
        await ask("ilk")

        let other = model.workspace.createGroup(name: "öteki")
        let second = try await model.sessions.openShell(in: other, cwd: home.appendingPathComponent("iki"))
        model.sessions.focus(second)
        await ask("ikinci")

        #expect(transcript == ["U:ilk", "A:bir", "U:ikinci", "A:ok"])
        #expect(service.requests.map(\.turn.isFirst) == [true, false])
        #expect(service.requests[1].turn.conversationID == "cli-1")
        #expect(service.requests[1].workingDirectory == first, "a continuation runs where the conversation opened")
        #expect(service.requests.allSatisfy { $0.model == nil })
    }

    @Test("with context on, the terminal in front is read, scrollback included; off, nothing is sent along")
    func terminalContext() async throws {
        model.selectAssistantAccount(profile().id)
        let lines = (1...1500).map { "satır \($0)" }
        let id = try await shell(buffer: lines)
        model.sessions.sessions[id]?.meta.title = "derleme"

        await ask("hata ne?")
        let context = try #require(service.requests.first?.context)
        #expect(context.kind == .terminal)
        #expect(context.title == "derleme")
        #expect(context.location == home.path)
        #expect(context.text.hasPrefix("satır 501\n"), "the last 1000 lines")
        #expect(context.text.hasSuffix("satır 1500"))
        #expect(model.assistant.messages.first?.contextLabel == "derleme")

        model.assistantIncludesContext = false
        await ask("peki şimdi?")
        #expect(service.requests[1].context == nil)
        #expect(model.assistant.messages[2].contextLabel == nil)
    }

    @Test("an empty terminal sends no context; no tab at all opens the conversation in the home directory")
    func noContent() async throws {
        model.selectAssistantAccount(profile().id)
        await ask("merhaba")
        #expect(service.requests[0].context == nil)
        #expect(service.requests[0].workingDirectory == FileManager.default.homeDirectoryForCurrentUser)

        model.resetAssistant()
        _ = try await shell(buffer: ["   ", ""])
        await ask("boş mu?")
        #expect(service.requests[1].context == nil)
    }

    @Test("an agent tab and an ssh terminal are told apart")
    func kinds() async throws {
        let work = profile()
        model.selectAssistantAccount(work.id)
        let agent = try await model.sessions.openAgent(profile: work, model: nil, in: group, cwd: home)
        (model.sessions.sessions[agent]?.engine as? FakeEngine)?.setBuffer(["> merhaba"])
        model.sessions.focus(agent)

        await ask("ne yapıyor?")
        #expect(service.requests[0].context?.kind == .agentTerminal)
    }

    @Test("an editor in front sends its current text, unsaved changes included")
    func documentContext() async throws {
        model.selectAssistantAccount(profile().id)
        _ = try await shell(buffer: ["kabuk"])
        let files = FakeTextFiles()
        let display = FakeEditorDisplay()
        model.textFiles = files
        model.editors.makeDisplay = { display }
        await files.put("diskteki\n", at: "/kovan-assistant-tests/notlar.md")
        let editor = model.editors.open(URL(fileURLWithPath: "/kovan-assistant-tests/notlar.md"), in: group)
        #expect(await eventually { model.editors.documents[editor]?.phase == .ready })
        display.texts[editor] = "kaydedilmemiş değişiklik"

        await ask("özetle")
        let context = try #require(service.requests.first?.context)
        #expect(context.kind == .document)
        #expect(context.title == "notlar.md")
        #expect(context.location == "/kovan-assistant-tests/notlar.md")
        #expect(context.text == "kaydedilmemiş değişiklik")
        #expect(service.requests[0].workingDirectory.path == "/kovan-assistant-tests")
    }

    @Test("another account opens a new conversation and says so; a model of another provider is dropped")
    func accountChange() async throws {
        let work = profile()
        model.selectAssistantAccount(work.id)
        model.selectAssistantModel("claude-sonnet-5-5")
        service.queue(.reply(AssistantReply(text: "bir", conversationID: "cli-1")))
        await ask("ilk")

        let personal = profile("Kişisel")
        model.selectAssistantAccount(personal.id)
        #expect(model.assistantModelID == "claude-sonnet-5-5", "same provider: the model stays")
        await ask("ikinci")

        #expect(
            transcript == [
                "U:ilk", "A:bir", "N:" + Strings.format("assistant.notice.accountChanged", "Kişisel"), "U:ikinci",
                "A:ok",
            ])
        #expect(service.requests[1].turn.isFirst)
        #expect(service.requests[1].turn.conversationID != "cli-1")
        #expect(service.requests[1].profile == personal)

        model.selectAssistantAccount(profile("Team", agent: .codex).id)
        #expect(model.assistantModelID == nil)
    }

    @Test("another model goes on with the same conversation")
    func modelChange() async throws {
        model.selectAssistantAccount(profile().id)
        service.queue(.reply(AssistantReply(text: "bir", conversationID: "cli-1")))
        await ask("ilk")
        model.selectAssistantModel("claude-opus-5-5")
        await ask("ikinci")

        #expect(!service.requests[1].turn.isFirst)
        #expect(service.requests[1].turn.conversationID == "cli-1")
        #expect(service.requests[1].model == opus)
        #expect(!transcript.contains { $0.hasPrefix("N:") })
    }

    @Test("removing the assistant's account disconnects it")
    func accountRemoved() {
        let work = profile()
        model.selectAssistantAccount(work.id)
        model.accounts.remove(work.id)
        #expect(model.assistantAccountID == nil)
        #expect(model.assistantAvailability == .noAccount)
    }

    @Test("a failure is shown in the transcript; a conversation that never got going is opened afresh")
    func failures() async throws {
        model.selectAssistantAccount(profile().id)
        service.queue(
            .failed("claude bulunamadı"),
            .reply(AssistantReply(text: "Not logged in", isError: true)),
            .reply(AssistantReply(text: "tamam", conversationID: "cli-9")))

        await ask("bir")
        await ask("iki")
        await ask("üç")

        #expect(transcript == ["U:bir", "E:claude bulunamadı", "U:iki", "E:Not logged in", "U:üç", "A:tamam"])
        #expect(service.requests.map(\.turn.isFirst) == [true, true, true])
        #expect(Set(service.requests.map(\.turn.conversationID)).count == 3)
    }

    @Test("nothing is sent for an empty draft, while an answer is awaited, or without an account")
    func notSent() async throws {
        let conversation = model.assistant
        conversation.draft = "merhaba"
        #expect(model.sendToAssistant() == nil)

        model.selectAssistantAccount(profile().id)
        conversation.draft = "  \n "
        #expect(model.sendToAssistant() == nil)

        service.hold()
        conversation.draft = "bir"
        let first = try #require(model.sendToAssistant())
        #expect(conversation.isBusy)
        conversation.draft = "iki"
        #expect(model.sendToAssistant() == nil)
        #expect(conversation.draft == "iki", "the draft stays for when the answer has come")
        service.release()
        await first.value
        #expect(!conversation.isBusy)
        #expect(service.requests.count == 1)
    }

    @Test("stopping ends the wait; an answer that arrives afterwards is not shown")
    func cancel() async throws {
        model.selectAssistantAccount(profile().id)
        service.hold()
        model.assistant.draft = "uzun soru"
        let task = try #require(model.sendToAssistant())

        model.cancelAssistant()
        #expect(!model.assistant.isBusy)
        service.release()
        await task.value

        #expect(transcript == ["U:uzun soru", "E:" + Strings.text("assistant.cancelled")])
    }

    @Test("a new chat clears the transcript and opens a new conversation")
    func reset() async throws {
        model.selectAssistantAccount(profile().id)
        service.queue(.reply(AssistantReply(text: "bir", conversationID: "cli-1")))
        await ask("ilk")

        model.resetAssistant()
        #expect(transcript.isEmpty)
        await ask("yeniden")

        #expect(service.requests[1].turn.isFirst)
        #expect(service.requests[1].turn.conversationID != "cli-1")
    }

    @Test("the CLI's own model list replaces the catalog for its account, asked once; the catalog stays without one")
    func cliModels() async throws {
        let listed = [
            CatalogModel(id: "gpt-6.2-sol", display: "GPT-6.2-Sol", short: "GPT-6.2-Sol"),
            CatalogModel(id: "gpt-6-luna", display: "GPT-6-Luna", short: "GPT-6-Luna"),
        ]
        service.list(listed, for: .claudeCode)
        let work = profile()
        model.selectAssistantAccount(work.id)
        #expect(await eventually { model.assistantModelLists[work.id] != nil })
        #expect(model.assistantModels(for: work) == listed)
        model.loadAssistantModels()
        #expect(service.modelRequests == 1, "asked once per account")

        model.selectAssistantModel("gpt-6-luna")
        #expect(model.assistantModel == ModelRef(id: "gpt-6-luna", displayName: "GPT-6-Luna", provider: .anthropic))

        service.list([], for: .claudeCode)
        let other = profile("Diğer")
        model.selectAssistantAccount(other.id)
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.assistantModels(for: other).map(\.id) == ["claude-opus-5-5", "claude-sonnet-5-5"])
    }

    @Test("while the answer is awaited the transcript knows since when and what the CLI is doing")
    func progress() async throws {
        model.selectAssistantAccount(profile().id)
        service.report(.thinking, .reading("/p/README.md"))
        service.hold()
        model.assistant.draft = "ne var?"
        let task = try #require(model.sendToAssistant())
        #expect(model.assistant.busySince != nil)
        #expect(await eventually { model.assistant.progress == .reading("/p/README.md") })
        #expect(
            AssistantPanelView.describe(.reading("/p/README.md"))
                == Strings.format("assistant.progress.reading", "README.md"))

        service.release()
        await task.value
        #expect(model.assistant.progress == nil)
        #expect(model.assistant.busySince == nil)
    }

    @Test("the assistant's choices survive a relaunch")
    func preferences() async {
        let storage = MemoryStorage()
        let preferences = MemoryWindowPreferences()
        let (first, _) = makeModel(storage)
        first.layout.preferences = preferences
        await first.restore()
        let work = AccountID()
        first.assistantAccountID = work
        first.assistantModelID = "claude-opus-5-5"
        first.assistantIncludesContext = false
        await first.shutdown()

        let (second, _) = makeModel(storage)
        second.layout.preferences = preferences
        await second.restore()
        #expect(second.assistantAccountID == work)
        #expect(second.assistantModelID == "claude-opus-5-5")
        #expect(!second.assistantIncludesContext)
    }

    @Test("a context longer than the limit keeps its end")
    func truncation() {
        let long = String(repeating: "a", count: AssistantContext.maxCharacters) + "SON"
        let context = AssistantContext(kind: .terminal, title: "t", location: nil, text: long)
        #expect(context.isTruncated)
        #expect(context.text.count == AssistantContext.maxCharacters)
        #expect(context.text.hasSuffix("SON"))
        #expect(!AssistantContext(kind: .document, title: "d", location: nil, text: "kısa").isTruncated)
    }
}
