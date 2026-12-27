import Foundation
import KovanCore
import Testing

@testable import KovanAgents

// The transcript lines are kept verbatim, one JSON object per line, as the CLIs write them.
// swiftlint:disable line_length

/// Model and context from the CLIs' own session transcripts (sdd 14.4). The lines follow the shape of
/// Claude Code 2.1 transcripts and Codex 0.175 rollout files.
@Suite("Session transcripts")
struct TranscriptTests {
    private func lines(_ text: String) -> [Data] {
        text.split(separator: "\n").map { Data($0.utf8) }
    }

    private func raw(_ agent: AgentKind, _ payload: String) -> RawHookEvent {
        RawHookEvent(agent: agent, event: "Stop", payload: Data(payload.utf8), receivedAt: Date())
    }

    // MARK: Claude Code

    @Test("Claude: the last main-thread assistant message gives model and context; subagents and synthetic are skipped")
    func claudeLastAssistant() throws {
        let transcript = lines(
            """
            {"type":"user","message":{"role":"user","content":"secret prompt text"}}
            {"type":"assistant","isSidechain":false,"message":{"model":"claude-opus-5-5","usage":{"input_tokens":4,"cache_creation_input_tokens":2000,"cache_read_input_tokens":30000,"output_tokens":120}}}
            {"type":"assistant","isSidechain":true,"message":{"model":"claude-haiku-5-5","usage":{"input_tokens":9,"cache_creation_input_tokens":0,"cache_read_input_tokens":90000,"output_tokens":5}}}
            {"type":"assistant","message":{"model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0}}}
            """)
        let events = ClaudeTranscript.events(from: transcript, catalog: try ModelCatalog.bundled())
        #expect(events.count == 2)
        guard case .modelChanged(let model) = events[0], case .contextUpdated(let usage) = events[1] else {
            Issue.record("unexpected events \(events)")
            return
        }
        #expect(model.id == "claude-opus-5-5")
        #expect(model.displayName == "Claude Opus 5.5")
        // Neither the subagent's nor the synthetic message replaces the last real one.
        #expect(usage.usedTokens == 32_004)
    }

    @Test("Claude: context is input + cache creation + cache read of the last message; window from the catalog")
    func claudeContext() throws {
        let transcript = lines(
            """
            {"type":"assistant","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":10,"cache_creation_input_tokens":5000,"cache_read_input_tokens":45000,"output_tokens":300}}}
            """)
        let events = ClaudeTranscript.events(from: transcript, catalog: try ModelCatalog.bundled())
        guard case .contextUpdated(let usage) = events.last else {
            Issue.record("no context")
            return
        }
        #expect(usage.usedTokens == 50_010)
        #expect(usage.windowTokens == 1_000_000)
        #expect(abs((usage.usedPercent ?? 0) - 5.001) < 0.001)
        #expect(usage.costUSD == nil)
    }

    @Test("Claude: an unknown model keeps its id; more than 200K in use means the 1M window")
    func claudeUnknownAndExtended() {
        let transcript = lines(
            """
            {"type":"assistant","message":{"model":"claude-future-9","usage":{"input_tokens":1,"cache_creation_input_tokens":0,"cache_read_input_tokens":350000}}}
            """)
        let events = ClaudeTranscript.events(from: transcript, catalog: ModelCatalog())
        guard case .modelChanged(let model) = events.first, case .contextUpdated(let usage) = events.last else {
            Issue.record("unexpected events \(events)")
            return
        }
        #expect(model.id == "claude-future-9" && model.displayName == "claude-future-9" && model.provider == .anthropic)
        #expect(usage.windowTokens == 1_000_000)
    }

    @Test("Claude: lines without usage, or that are not JSON, produce nothing")
    func claudeNothing() {
        let transcript = lines(
            """
            {"type":"summary","summary":"x"}
            not json at all "assistant" "usage"
            """)
        #expect(ClaudeTranscript.events(from: transcript, catalog: ModelCatalog()).isEmpty)
    }

    // MARK: Codex

    @Test("Codex: the turn's model and the last request's tokens against the model's window")
    func codexTokenCount() throws {
        let transcript = lines(
            """
            {"timestamp":"2026-12-09T05:00:00Z","type":"session_meta","payload":{"id":"s","cwd":"/tmp"}}
            {"timestamp":"2026-12-09T05:00:01Z","type":"turn_context","payload":{"cwd":"/tmp","model":"gpt-6.2-sol","approval_policy":"on-request"}}
            {"timestamp":"2026-12-09T05:00:02Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":null}}
            {"timestamp":"2026-12-09T05:00:03Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":90000,"cached_input_tokens":80000,"output_tokens":2000,"reasoning_output_tokens":500,"total_tokens":92000},"last_token_usage":{"input_tokens":30000,"cached_input_tokens":28000,"output_tokens":800,"reasoning_output_tokens":100,"total_tokens":30800},"model_context_window":272000}}}
            """)
        let events = CodexTranscript.events(from: transcript, catalog: try ModelCatalog.bundled())
        guard case .modelChanged(let model) = events.first, case .contextUpdated(let usage) = events.last else {
            Issue.record("unexpected events \(events)")
            return
        }
        #expect(model.id == "gpt-6.2-sol" && model.displayName == "GPT-6.2-Sol")
        #expect(usage.usedTokens == 30_800)
        #expect(usage.windowTokens == 272_000)
    }

    @Test("Codex: the account's limits come from the rollout's token_count lines, with the line's own time")
    func codexRateLimits() throws {
        let transcript = lines(
            """
            {"timestamp":"2026-12-15T10:00:00.250Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex","limit_name":null,"primary":{"used_percent":12.0,"window_minutes":300,"resets_at":1800003600},"secondary":{"used_percent":40.0,"window_minutes":10080,"resets_at":1800400000},"credits":{"has_credits":false,"unlimited":false,"balance":null},"plan_type":"pro"}}}
            {"timestamp":"2026-12-15T10:05:00Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex","primary":{"used_percent":17.5,"window_minutes":300,"resets_at":1800003600},"secondary":{"used_percent":41.0,"window_minutes":10080,"resets_at":1800400000}}}}
            {"timestamp":"2026-12-15T10:06:00Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex_other","limit_name":"gpt-6.2-sol","primary":{"used_percent":3.0,"window_minutes":10080,"resets_at":1800400000},"secondary":null}}}
            {"timestamp":"2026-12-15T10:07:00Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":null}}
            """)
        let events = CodexTranscript.events(from: transcript, catalog: ModelCatalog())
        guard events.count == 1, case .accountUsageUpdated(let usage) = events[0] else {
            Issue.record("unexpected events \(events)")
            return
        }
        #expect(!usage.isComplete, "a line names one set of limits; the rest stays known")
        #expect(usage.windows.map(\.id) == ["fiveHour", "sevenDay", "sevenDay:Gpt-6.2-sol"])
        #expect(usage.windows.map(\.usedPercent) == [17.5, 41, 3], "the last line of a limit wins")
        #expect(usage.windows[0].resetsAt == Date(timeIntervalSince1970: 1_800_003_600))
        let written = try #require(usage.windows[0].reportedAt)
        #expect(Int(written.timeIntervalSince1970) == 1_797_329_100, "10:05 on 2026-12-15, the line's own time")
    }

    @Test("Codex: a window is told by its length, an older line by position, an unknown length by name")
    func codexWindowKinds() {
        let written = Date(timeIntervalSince1970: 1_800_000_000)
        let byPosition = CodexTranscript.limits(
            ["primary": ["used_percent": 5, "resets_in_seconds": 600], "secondary": ["used_percent": 6]],
            writtenAt: written)
        #expect(byPosition.map(\.kind) == [.fiveHour, .sevenDay])
        #expect(byPosition[0].resetsAt == written.addingTimeInterval(600))
        #expect(byPosition[1].resetsAt == nil)

        let odd = CodexTranscript.limits(
            ["primary": ["used_percent": 250, "window_minutes": 43_200], "secondary": ["window_minutes": 300]],
            writtenAt: nil)
        #expect(odd.map(\.id) == ["other:30d"])
        #expect(odd[0].usedPercent == 100 && odd[0].reportedAt == nil)
        #expect(CodexTranscript.limits(nil, writtenAt: nil).isEmpty)
    }

    @Test("Codex: a model without token counts yet gives only the model")
    func codexModelOnly() {
        let transcript = lines(
            """
            {"type":"turn_context","payload":{"model":"gpt-5.5-codex"}}
            """)
        let events = CodexTranscript.events(from: transcript, catalog: ModelCatalog())
        #expect(events.count == 1)
        if case .modelChanged(let model) = events.first { #expect(model.provider == .openai) }
    }

    // MARK: Path

    @Test("only an absolute .jsonl transcript_path is used")
    func transcriptPath() {
        let adapter = CodexAdapter()
        #expect(
            adapter.transcriptPath(in: raw(.codex, #"{"transcript_path":"/x/rollout-1.jsonl"}"#))?.path
                == "/x/rollout-1.jsonl")
        #expect(adapter.transcriptPath(in: raw(.codex, #"{"transcript_path":"rel/rollout.jsonl"}"#)) == nil)
        #expect(adapter.transcriptPath(in: raw(.codex, #"{"transcript_path":"/etc/passwd"}"#)) == nil)
        #expect(adapter.transcriptPath(in: raw(.codex, #"{}"#)) == nil)
        #expect(ClaudeCodeAdapter().transcriptPath(in: raw(.claudeCode, #"{"transcript_path":"/p/s.jsonl"}"#)) != nil)
    }
}

// swiftlint:enable line_length

/// Reading only what was added since the last read.
@Suite("Transcript reader")
struct TranscriptUsageReaderTests {
    private func file() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-transcript-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("session.jsonl")
    }

    private func append(_ text: String, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    private func strings(_ lines: [Data]) -> [String] { lines.map { String(bytes: $0, encoding: .utf8) ?? "" } }

    @Test("new complete lines only; a line still being written waits for the next read")
    func incremental() async throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let reader = TranscriptUsageReader()
        let session = SessionID(raw: UUID())

        try append("one\ntwo\nthr", to: url)
        #expect(strings(await reader.newLines(for: session, at: url)) == ["one", "two"])
        #expect(await reader.newLines(for: session, at: url).isEmpty)
        try append("ee\nfour\n", to: url)
        #expect(strings(await reader.newLines(for: session, at: url)) == ["three", "four"])
    }

    @Test("a long transcript is read from near its end, starting at a whole line")
    func tail() async throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let filler = String(repeating: "x", count: 1000) + "\n"
        try append(String(repeating: filler, count: 600) + "last\n", to: url)
        let lines = strings(await TranscriptUsageReader().newLines(for: SessionID(raw: UUID()), at: url))
        #expect(lines.last == "last")
        #expect(lines.count < 600)
        #expect(lines.dropLast().allSatisfy { $0.count == 1000 })
    }

    @Test("a truncated or replaced file is read again from its end; a directory or missing file gives nothing")
    func truncatedAndInvalid() async throws {
        let url = try file()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let reader = TranscriptUsageReader()
        let session = SessionID(raw: UUID())
        try append("a\nb\n", to: url)
        _ = await reader.newLines(for: session, at: url)
        try Data("c\n".utf8).write(to: url)
        #expect(strings(await reader.newLines(for: session, at: url)) == ["c"])

        #expect(await reader.newLines(for: session, at: url.deletingLastPathComponent()).isEmpty)
        #expect(await reader.newLines(for: session, at: url.appendingPathExtension("missing")).isEmpty)
    }
}
