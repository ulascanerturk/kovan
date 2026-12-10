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
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var requests: [AssistantRequest] { state.withLock { $0.requests } }

    /// The answers to give, in order; after them a plain "ok".
    func queue(_ outcomes: AssistantOutcome...) {
        state.withLock { $0.outcomes.append(contentsOf: outcomes) }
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

    func send(_ request: AssistantRequest) async -> AssistantOutcome {
        let holds = state.withLock { state in
            state.requests.append(request)
            return state.holds
        }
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
    }

    private func profile(_ name: String = "Work", agent: AgentKind = .claudeCode) -> AccountProfile {
        let profile = AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: String(name.prefix(1)), colorToken: "teal",
            provider: agent == .claudeCode ? .anthropic : .openai, agent: agent,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/\(name)"))
        fixture.model.accounts.save(profile)
        return profile
    }

    private func agentSession(_ profile: AccountProfile, model: ModelRef? = nil) async throws -> SessionID {
        let group = fixture.model.workspace.groups.first?.id ?? fixture.model.workspace.createGroup(name: "g")
        return try await fixture.model.sessions.openAgent(profile: profile, model: model, in: group, cwd: home)
    }

    private func ask(_ text: String, in id: SessionID) async {
        fixture.model.sessions.sessions[id]?.assistant.draft = text
        await fixture.model.sendToAssistant(id)?.value
    }

    private func transcript(_ id: SessionID) -> [String] {
        (fixture.model.sessions.sessions[id]?.assistant.messages ?? []).map { message in
            switch message.role {
            case .user: "U:" + message.text
            case .assistant: "A:" + message.text
            case .error: "E:" + message.text
            }
        }
    }

    @Test("the assistant is available only where a model is connected through an account")
    func availability() async throws {
        let model = fixture.model
        #expect(model.assistantAvailability(for: nil) == .noSession)

        let group = model.workspace.createGroup(name: "g")
        let shell = try await model.sessions.openShell(in: group, cwd: home)
        #expect(model.assistantAvailability(for: shell) == .noModel)

        // An agent started by hand in that shell: a model, but no account Kovan knows.
        model.sessions.apply(
            .sessionStarted(agentSessionID: "a", model: opus, source: .startup), from: .claudeCode, to: shell)
        #expect(model.assistantAvailability(for: shell) == .noAccount)

        let work = profile()
        let agent = try await agentSession(work)
        #expect(model.assistantAvailability(for: agent) == .available(work))

        let codex = try await agentSession(profile("Team", agent: .codex))
        #expect(model.assistantAvailability(for: codex) == .unsupported)

        model.assistantService = nil
        #expect(model.assistantAvailability(for: agent) == .unsupported)
    }

    @Test("the first message opens the assistant's own conversation with the session's account, model and directory")
    func firstMessage() async throws {
        let work = profile()
        let id = try await agentSession(work, model: opus)
        service.queue(.reply(AssistantReply(text: "Merhaba!", conversationID: "cli-1")))
        let conversation = try #require(fixture.model.sessions.sessions[id]?.assistant)
        let opened = conversation.conversationID

        await ask("  bu proje ne yapıyor?  ", in: id)

        let request = try #require(service.requests.first)
        #expect(request.profile == work)
        #expect(request.model == opus)
        #expect(request.message == "bu proje ne yapıyor?")
        #expect(request.workingDirectory == home)
        #expect(request.turn == AssistantTurn(conversationID: opened, isFirst: true))
        #expect(UUID(uuidString: opened) != nil, "the CLI wants a UUID")
        #expect(transcript(id) == ["U:bu proje ne yapıyor?", "A:Merhaba!"])
        #expect(conversation.draft.isEmpty)
        #expect(!conversation.isBusy)
    }

    @Test("later messages continue the conversation the CLI named")
    func laterMessages() async throws {
        let id = try await agentSession(profile())
        service.queue(
            .reply(AssistantReply(text: "bir", conversationID: "cli-1")),
            .reply(AssistantReply(text: "iki", conversationID: "cli-2")))

        await ask("ilk", in: id)
        await ask("ikinci", in: id)
        await ask("üçüncü", in: id)

        #expect(service.requests.map(\.turn.isFirst) == [true, false, false])
        #expect(service.requests[1].turn.conversationID == "cli-1")
        #expect(service.requests[2].turn.conversationID == "cli-2")
        #expect(transcript(id) == ["U:ilk", "A:bir", "U:ikinci", "A:iki", "U:üçüncü", "A:ok"])
    }

    @Test("a failure is shown in the transcript; a conversation that never got going is opened afresh")
    func failures() async throws {
        let id = try await agentSession(profile())
        service.queue(
            .failed("claude bulunamadı"),
            .reply(AssistantReply(text: "Not logged in", isError: true)),
            .reply(AssistantReply(text: "tamam", conversationID: "cli-9")))

        await ask("bir", in: id)
        await ask("iki", in: id)
        await ask("üç", in: id)

        #expect(transcript(id) == ["U:bir", "E:claude bulunamadı", "U:iki", "E:Not logged in", "U:üç", "A:tamam"])
        #expect(service.requests.map(\.turn.isFirst) == [true, true, true])
        #expect(Set(service.requests.map(\.turn.conversationID)).count == 3)
    }

    @Test("nothing is sent for an empty draft, while an answer is awaited, or where the assistant is unavailable")
    func notSent() async throws {
        let model = fixture.model
        let id = try await agentSession(profile())
        let conversation = try #require(model.sessions.sessions[id]?.assistant)

        conversation.draft = "  \n "
        #expect(model.sendToAssistant(id) == nil)

        service.hold()
        conversation.draft = "bir"
        let first = try #require(model.sendToAssistant(id))
        #expect(conversation.isBusy)
        conversation.draft = "iki"
        #expect(model.sendToAssistant(id) == nil)
        #expect(conversation.draft == "iki", "the draft stays for when the answer has come")
        service.release()
        await first.value
        #expect(!conversation.isBusy)
        #expect(service.requests.count == 1)

        let shell = try await model.sessions.openShell(in: try #require(model.workspace.groups.first?.id), cwd: home)
        model.sessions.sessions[shell]?.assistant.draft = "merhaba"
        #expect(model.sendToAssistant(shell) == nil)
    }

    @Test("stopping ends the wait; an answer that arrives afterwards is not shown")
    func cancel() async throws {
        let model = fixture.model
        let id = try await agentSession(profile())
        let conversation = try #require(model.sessions.sessions[id]?.assistant)
        service.hold()
        conversation.draft = "uzun soru"
        let task = try #require(model.sendToAssistant(id))

        model.cancelAssistant(id)
        #expect(!conversation.isBusy)
        service.release()
        await task.value

        #expect(transcript(id) == ["U:uzun soru", "E:" + Strings.text("assistant.cancelled")])
    }

    @Test("a new chat clears the transcript and opens a new conversation")
    func reset() async throws {
        let model = fixture.model
        let id = try await agentSession(profile())
        service.queue(.reply(AssistantReply(text: "bir", conversationID: "cli-1")))
        await ask("ilk", in: id)

        model.resetAssistant(id)
        #expect(transcript(id).isEmpty)
        await ask("yeniden", in: id)

        #expect(service.requests[1].turn.isFirst)
        #expect(service.requests[1].turn.conversationID != "cli-1")
    }

    @Test("every session has a conversation of its own")
    func perSession() async throws {
        let work = profile()
        let one = try await agentSession(work)
        let two = try await agentSession(work)

        await ask("bir", in: one)
        await ask("iki", in: two)

        #expect(transcript(one) == ["U:bir", "A:ok"])
        #expect(transcript(two) == ["U:iki", "A:ok"])
        #expect(service.requests[0].turn.conversationID != service.requests[1].turn.conversationID)
    }
}
