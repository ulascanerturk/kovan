import Foundation
import KovanCore
import Testing

@testable import KovanAgents

enum Fixture {
    static func claude(_ name: String) throws -> RawHookEvent {
        let url = try #require(
            Bundle.module.url(
                forResource: name, withExtension: "json", subdirectory: "Fixtures/hooks/claude-code/2.1.339-docs"))
        return RawHookEvent(
            agent: .claudeCode,
            event: String(name.split(separator: ".")[0]),
            payload: try Data(contentsOf: url),
            receivedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }
}

@Suite("Claude Code contract: fixtures → AgentEvent")
struct ClaudeNormalizerTests {
    private let adapter = ClaudeCodeAdapter()

    @Test("session start carries the CLI session, the model and the source")
    func sessionStart() throws {
        let model = ModelRef(id: "claude-opus-5-5", displayName: "claude-opus-5-5", provider: .anthropic)
        #expect(
            adapter.normalize(try Fixture.claude("SessionStart"))
                == [.sessionStarted(agentSessionID: "abc123", model: model, source: .startup)])
        #expect(
            adapter.normalize(try Fixture.claude("SessionStart.resume-no-model"))
                == [.sessionStarted(agentSessionID: "abc123", model: nil, source: .resume)])
    }

    @Test("a prompt is passed on for classification")
    func prompt() throws {
        #expect(
            adapter.normalize(try Fixture.claude("UserPromptSubmit"))
                == [.promptSubmitted(text: "checkout akışı için testleri yaz")])
    }

    @Test("tool events carry a command prefix or a file extension, and the file a writing tool names")
    func tools() throws {
        #expect(
            adapter.normalize(try Fixture.claude("PreToolUse")).map(\.withoutCall)
                == [
                    .toolWillRun(
                        name: "Bash", input: ToolInputSummary(commandPrefix: "npm test --", fileExtension: nil))
                ])
        // The path is for the changes pane's attribution (design §10.2); the strings being replaced are
        // not in the summary.
        let edited = ToolInputSummary(
            commandPrefix: nil, fileExtension: "ts",
            writtenPaths: ["/home/user/my-project/src/checkout/Handler.test.TS"])
        #expect(
            adapter.normalize(try Fixture.claude("PreToolUse.edit")).map(\.withoutCall) == [
                .toolWillRun(name: "Edit", input: edited)
            ])
        #expect(
            adapter.normalize(try Fixture.claude("PostToolUse")).map(\.withoutCall) == [
                .toolDidRun(name: "Bash", ok: true)
            ])
    }

    @Test("a permission request becomes an approval with a one-line command and the tool's description")
    func permissionRequest() throws {
        let events = adapter.normalize(try Fixture.claude("PermissionRequest"))
        let expected = ApprovalRequest(
            id: "550e8400-e29b-41d4-a716-446655440000", toolName: "Bash",
            command: "docker compose up -d postgres-test", explanation: "Start the test database",
            call: ToolCall(
                kind: .shell, commandText: "docker compose up -d postgres-test\necho done",
                workingDirectory: "/home/user/my-project", isMultiline: true,
                // The digest covers the whole input except the description (design §12.1).
                inputDigest: ApprovalToolCall.inputDigest(["command": "docker compose up -d postgres-test\necho done"]))
        )
        #expect(events == [.approvalRequested(expected)])
    }

    @Test("notifications are split into approval fallback, waiting for input and plain notices")
    func notifications() throws {
        let fallback = ApprovalRequest(id: "abc123", toolName: "", command: "Claude needs your permission to use Bash")
        #expect(
            adapter.normalize(try Fixture.claude("Notification.permission_prompt")) == [.approvalRequested(fallback)])
        #expect(
            adapter.normalize(try Fixture.claude("Notification.idle_prompt"))
                == [.awaitingInput(message: "Claude is waiting for your input")])
        #expect(
            adapter.normalize(try Fixture.claude("Notification.auth_success"))
                == [.notification(title: "Claude Code", body: "Signed in")])
    }

    @Test("turn and session endings")
    func endings() throws {
        #expect(adapter.normalize(try Fixture.claude("Stop")) == [.turnCompleted])
        #expect(
            adapter.normalize(try Fixture.claude("StopFailure"))
                == [.turnFailed(message: "rate_limit: Rate limit reached")])
        #expect(adapter.normalize(try Fixture.claude("SessionEnd")) == [.sessionEnded(reason: "prompt_input_exit")])
        #expect(adapter.normalize(try Fixture.claude("PreCompact")) == [.compacting])
    }

    @Test("every window under rate_limits is taken: the documented ones, a model's own, and one without a known name")
    func rateLimitWindows() throws {
        let limits: [String: Any] = [
            "five_hour": ["used_percentage": 30, "resets_at": 1_800_003_600],
            "seven_day": ["used_percentage": 22.4, "resets_at": 1_800_400_000],
            "seven_day_fable": ["used_percentage": 51, "resets_at": 1_800_400_000],
            "seven_day_sonnet_4": ["used_percentage": 3],
            "spend_limit": ["used_percentage": 140, "used_usd": 70, "limit_usd": 50, "period": "monthly"],
            "monthly_bonus": ["used_percentage": 7],
            "note": "not a window", "broken": ["resets_at": 1], "nothing": NSNull(),
        ]
        let usage = try #require(ClaudeEventNormalizer.accountUsage(limits))
        #expect(
            usage.windows.map(\.id) == [
                "fiveHour", "sevenDay", "sevenDay:Fable", "sevenDay:Sonnet 4", "spendLimit", "other:Monthly Bonus",
            ])
        #expect(usage.windows.map(\.usedPercent) == [30, 22.4, 51, 3, 100, 7])
        #expect(usage.windows[0].resetsAt == Date(timeIntervalSince1970: 1_800_003_600))
        #expect(usage.windows[3].resetsAt == nil)
        #expect(!usage.isComplete, "the status line has no weekly limit of a single model: what is known of it stays")
        #expect(usage.windows.allSatisfy { $0.reportedAt == nil }, "stamped when the report is taken in")
        #expect(ClaudeEventNormalizer.accountUsage(nil) == nil)
        #expect(ClaudeEventNormalizer.accountUsage(["note": "x"]) == nil)
    }

    @Test("the status line yields the model and the context usage; early nulls yield only what is known")
    func statusLine() throws {
        let usage = ContextUsage(usedTokens: 15500, windowTokens: 200_000, usedPercent: 8, costUSD: 0.01234)
        #expect(
            adapter.normalize(try Fixture.claude("StatusLine"))
                == [
                    .modelChanged(ModelRef(id: "claude-opus-5-5", displayName: "Opus", provider: .anthropic)),
                    .contextUpdated(usage),
                    .accountUsageUpdated(
                        AccountUsage(
                            windows: [
                                UsageWindow(
                                    kind: .fiveHour, usedPercent: 23.5,
                                    resetsAt: Date(timeIntervalSince1970: 1_738_425_600))
                            ], isComplete: false)),
                ])
        #expect(
            adapter.normalize(try Fixture.claude("StatusLine.early"))
                == [
                    .modelChanged(
                        ModelRef(id: "claude-sonnet-5-5", displayName: "claude-sonnet-5-5", provider: .anthropic))
                ])
    }

    @Test(
        "unknown events and broken payloads produce no events and never fail",
        arguments: [("FutureEvent", "{}"), ("PreToolUse", "not json"), ("StatusLine", "[]"), ("Notification", "{}")]
    )
    func tolerant(event: String, payload: String) {
        let raw = RawHookEvent(agent: .claudeCode, event: event, payload: Data(payload.utf8), receivedAt: Date())
        let events = adapter.normalize(raw)
        if event == "PreToolUse" {
            #expect(events == [.toolWillRun(name: "?", input: ToolInputSummary())])
        } else {
            #expect(events.isEmpty)
        }
    }

    @Test("decisions are written in the PermissionRequest hook output format")
    func decisionOutput() throws {
        let request = try Fixture.claude("PermissionRequest")
        let allow = try #require(adapter.decisionOutput(for: .allowOnce, request: request))
        #expect(
            allow == #"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#)
        #expect(adapter.decisionOutput(for: .allowForSession, request: request) == allow)

        let deny = try #require(adapter.decisionOutput(for: .deny, request: request))
        let parsed = try #require(try JSONSerialization.jsonObject(with: Data(deny.utf8)) as? [String: [String: Any]])
        let decision = try #require(parsed["hookSpecificOutput"]?["decision"] as? [String: String])
        #expect(decision["behavior"] == "deny")
        #expect(decision["message"]?.isEmpty == false)

        #expect(adapter.decisionOutput(for: .allowOnce, request: try Fixture.claude("PreToolUse")) == nil)
    }
}
