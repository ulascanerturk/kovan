import Foundation
import Testing

@testable import KovanCore

@Suite("Domain model types")
struct ModelTypesTests {
    private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    static let agentRawValues: [(AgentKind, String)] = [
        (.claudeCode, "claude-code"), (.codex, "codex"), (.geminiCLI, "gemini-cli"), (.generic, "generic"),
        (.none, "none"),
    ]

    @Test("agent kinds keep their stored raw values", arguments: agentRawValues)
    func agentRawValue(_ item: (AgentKind, String)) throws {
        #expect(item.0.rawValue == item.1)
        #expect(AgentKind(rawValue: item.1) == item.0)
        #expect(try JSONEncoder().encode(item.0) == Data("\"\(item.1)\"".utf8))
    }

    @Test("the enum raw values are the stored contract")
    func enumRawValues() {
        #expect(ProviderKind.allCases.map(\.rawValue) == ["anthropic", "openai", "google", "local", "custom"])
        #expect(
            Purpose.allCases.map(\.rawValue)
                == ["code", "review", "test", "debug", "docs", "deploy", "refactor", "research", "shell"])
        #expect(PurposeSource.automatic.rawValue == "automatic" && PurposeSource.manual.rawValue == "manual")
        #expect(
            SessionStatus.allCases.map(\.rawValue)
                == [
                    "starting", "idle", "running", "awaitingApproval", "awaitingInput", "completed", "failed", "exited",
                ])
        #expect(ApprovalDecision.allCases.map(\.rawValue) == ["allowOnce", "allowForSession", "deny"])
    }

    @Test("an identifier encodes as a bare UUID string")
    func identifierEncoding() throws {
        let id = SessionID(raw: UUID(uuidString: "5B1E3C34-5A5C-4B0E-9C0B-0C8F2B6D2A11")!)
        let json = try String(bytes: JSONEncoder().encode(id), encoding: .utf8)
        #expect(json == "\"5B1E3C34-5A5C-4B0E-9C0B-0C8F2B6D2A11\"")
        #expect(try roundTrip(id) == id)
        #expect(try roundTrip(WorkspaceID()) != WorkspaceID())
    }

    @Test("a tab group survives a JSON round trip")
    func tabGroupRoundTrip() throws {
        let group = TabGroup(
            id: GroupID(), name: "ödeme-servisi", rootDirectory: URL(fileURLWithPath: "/work/odeme"),
            colorToken: "group.honey", isCollapsed: true, sortIndex: 3)
        #expect(try roundTrip(group) == group)
        let bare = TabGroup(id: GroupID(), name: "x")
        #expect(try roundTrip(bare) == bare)
    }

    @Test("an account profile survives a JSON round trip, keychain references included")
    func accountProfileRoundTrip() throws {
        let id = AccountID()
        let profile = AccountProfile(
            id: id, displayName: "Şirket", badgeLetter: "Ş", colorToken: "account.teal", provider: .google,
            agent: .geminiCLI, planLabel: "API anahtarı", configDirectory: URL(fileURLWithPath: "/cfg"),
            environment: ["LANG": "tr_TR.UTF-8"],
            secretRefs: ["GEMINI_API_KEY": KeychainRef(service: "app.kovan.account", account: id.raw.uuidString)],
            defaultModelID: "gemini-3-pro", sortIndex: 2)
        let decoded = try roundTrip(profile)
        #expect(decoded == profile)
        #expect(decoded.badgeLetter == "Ş")
        #expect(decoded.sortIndex == 2)
    }

    @Test("the badge letter keeps one grapheme cluster")
    func badgeLetterIsOneGrapheme() {
        let profile = AccountProfile(
            id: AccountID(), displayName: "x", badgeLetter: "Şirket", colorToken: "c", provider: .custom,
            agent: .generic)
        #expect(profile.badgeLetter == "Ş")
        let empty = AccountProfile(
            id: AccountID(), displayName: "x", badgeLetter: "", colorToken: "c", provider: .custom, agent: .generic)
        #expect(empty.badgeLetter.isEmpty)
    }

    @Test("session metadata survives a JSON round trip with every field set")
    func sessionMetaRoundTrip() throws {
        let meta = SessionMeta(
            id: SessionID(), groupID: GroupID(), title: "Checkout refactor", titleIsUserSet: true,
            workingDirectory: URL(fileURLWithPath: "/work/checkout"), gitBranch: "feat/checkout",
            launchCommand: ["claude", "--model", "opus"], agent: .claudeCode, accountID: AccountID(),
            modelID: "claude-opus-5-5", modelDisplayName: "Claude Opus 5.5", agentSessionID: "abc",
            purpose: .refactor, purposeSource: .manual, status: .awaitingApproval, hasUnreadCompletion: true,
            context: ContextUsage(usedTokens: 1200, windowTokens: 200_000, usedPercent: 0.6, costUSD: 0.42),
            sortIndex: 4, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            lastActivityAt: Date(timeIntervalSince1970: 1_700_000_500))
        #expect(try roundTrip(meta) == meta)
    }

    @Test("session metadata with only the required fields round-trips and defaults to a starting shell")
    func sessionMetaMinimal() throws {
        let meta = SessionMeta(
            id: SessionID(), groupID: GroupID(), title: "zsh", workingDirectory: URL(fileURLWithPath: "/tmp"),
            createdAt: Date(timeIntervalSince1970: 0), lastActivityAt: Date(timeIntervalSince1970: 0))
        #expect(try roundTrip(meta) == meta)
        #expect(meta.status == .starting && meta.agent == .none && meta.purpose == .shell)
    }

    @Test("the shared helper types survive a JSON round trip")
    func helperTypesRoundTrip() throws {
        #expect(
            try roundTrip(ModelRef(id: "m", displayName: "M", provider: .openai))
                == ModelRef(id: "m", displayName: "M", provider: .openai))
        #expect(try roundTrip(Fixtures.request) == Fixtures.request)
        let summary = ToolInputSummary(commandPrefix: "git diff", fileExtension: "md")
        #expect(try roundTrip(summary) == summary)
        for source in StartSource.allCases { #expect(try roundTrip(source) == source) }
        for decision in ApprovalDecision.allCases { #expect(try roundTrip(decision) == decision) }
    }

    @Test("a raw hook event keeps its payload bytes")
    func rawHookEvent() {
        let event = RawHookEvent(agent: .codex, event: "PreToolUse", payload: Data("{}".utf8), receivedAt: Fixtures.now)
        #expect(event.payload == Data("{}".utf8))
        #expect(event == event)
    }
}
