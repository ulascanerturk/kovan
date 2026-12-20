import Foundation
import KovanCore
import Testing

@testable import KovanAgents

/// Contract checks over the payloads recorded from real CLIs (`scripts/record-hook-fixtures.sh`).
///
/// Every fixture folder of an agent except the documentation-derived ones (`…docs…`) is a recording. Each
/// payload must be a JSON object, carry the fields the normalizer reads, and map to the expected kind of
/// `AgentEvent`. With no recording present the suite has nothing to check.
@Suite("Recorded hook fixtures → AgentEvent")
struct RecordedFixtureTests {
    struct Recording: CustomTestStringConvertible {
        let agent: AgentKind
        let folder: String
        let file: URL
        var event: String { String(file.lastPathComponent.split(separator: ".")[0]) }
        var testDescription: String { "\(folder)/\(file.lastPathComponent)" }
    }

    static let recordings: [Recording] = {
        guard let root = Bundle.module.resourceURL?.appendingPathComponent("Fixtures/hooks") else { return [] }
        let manager = FileManager.default
        var found: [Recording] = []
        for (agentFolder, agent) in [("claude-code", AgentKind.claudeCode), ("codex", .codex)] {
            let base = root.appendingPathComponent(agentFolder)
            let versions = (try? manager.contentsOfDirectory(atPath: base.path)) ?? []
            for version in versions.sorted() where !version.contains("docs") {
                let folder = base.appendingPathComponent(version)
                let files = (try? manager.contentsOfDirectory(atPath: folder.path)) ?? []
                for file in files.sorted() where file.hasSuffix(".json") {
                    found.append(
                        Recording(
                            agent: agent, folder: "\(agentFolder)/\(version)",
                            file: folder.appendingPathComponent(file)))
                }
            }
        }
        return found
    }()

    /// The payload fields the normalizers read, per event.
    static let requiredFields: [String: [String]] = [
        "SessionStart": ["session_id", "source"],
        "UserPromptSubmit": ["session_id", "prompt"],
        "PreToolUse": ["session_id", "tool_name", "tool_input"],
        "PostToolUse": ["session_id", "tool_name"],
        "PostToolUseFailure": ["session_id", "tool_name"],
        "PermissionRequest": ["session_id", "tool_name", "tool_input"],
        "Notification": ["session_id", "message"],
        "Stop": ["session_id"],
        "StopFailure": ["session_id"],
        "SessionEnd": ["session_id"],
        "PreCompact": ["session_id"],
        "StatusLine": ["session_id", "model"],
    ]

    /// The kind of `AgentEvent` the first normalized event must have, per event.
    static let expectedKind: [String: String] = [
        "SessionStart": "sessionStarted",
        "UserPromptSubmit": "promptSubmitted",
        "PreToolUse": "toolWillRun",
        "PostToolUse": "toolDidRun",
        "PostToolUseFailure": "toolDidRun",
        "PermissionRequest": "approvalRequested",
        "Stop": "turnCompleted",
        "StopFailure": "turnFailed",
        "SessionEnd": "sessionEnded",
        "PreCompact": "compacting",
    ]

    private static func kind(of event: AgentEvent) -> String {
        String(String(describing: event).prefix { $0 != "(" })
    }

    @Test("each recorded payload carries the fields Kovan reads and maps to its event", arguments: recordings)
    func contract(_ recording: Recording) throws {
        let data = try Data(contentsOf: recording.file)
        let payload = try #require((try JSONSerialization.jsonObject(with: data)) as? [String: Any])
        for field in Self.requiredFields[recording.event] ?? [] {
            #expect(payload[field] != nil, "\(recording.testDescription) has no '\(field)'")
        }
        if let name = payload["hook_event_name"] as? String {
            #expect(name == recording.event)
        }

        let raw = RawHookEvent(agent: recording.agent, event: recording.event, payload: data, receivedAt: Date())
        let events =
            recording.agent == .claudeCode ? ClaudeCodeAdapter().normalize(raw) : CodexAdapter().normalize(raw)
        if let expected = Self.expectedKind[recording.event] {
            #expect(events.first.map(Self.kind) == expected)
        }
        switch events.first {
        case .sessionStarted(let id, _, _)?:
            #expect(id?.isEmpty == false)
        case .toolWillRun(let name, _, _)?, .toolDidRun(let name, _, _)?:
            #expect(!name.isEmpty)
        case .approvalRequested(let request)?:
            #expect(!request.toolName.isEmpty || recording.event == "Notification")
        default:
            break
        }
        if recording.event == "StatusLine" {
            #expect(events.contains { Self.kind(of: $0) == "modelChanged" })
        }
    }
}
