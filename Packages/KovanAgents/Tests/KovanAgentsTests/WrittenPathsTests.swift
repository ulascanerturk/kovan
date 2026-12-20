import Foundation
import KovanCore
import Testing

@testable import KovanAgents

/// The files a tool is about to write, as the changes pane's attribution needs them (design §10.2).
@Suite("Written paths of a tool")
struct WrittenPathsTests {
    private func summary(tool: String, input: [String: Any]) -> ToolInputSummary {
        ClaudeEventNormalizer.toolSummary(["tool_name": tool, "tool_input": input])
    }

    @Test(
        "a writing tool names its file",
        arguments: [
            ("Edit", "file_path"), ("Write", "file_path"), ("MultiEdit", "file_path"),
            ("NotebookEdit", "notebook_path"), ("write_file", "path"), ("replace", "file_path"),
        ])
    func writingTools(tool: String, key: String) {
        #expect(summary(tool: tool, input: [key: "/repo/src/app.swift"]).writtenPaths == ["/repo/src/app.swift"])
    }

    @Test("a tool that reads, searches or runs a command names no file", arguments: ["Read", "Grep", "Glob", "Bash"])
    func readingTools(tool: String) {
        let input: [String: Any] = ["file_path": "/repo/a.swift", "path": "/repo", "command": "sed -i s/a/b/ a.swift"]
        let result = summary(tool: tool, input: input)
        #expect(result.writtenPaths.isEmpty)
        #expect(result.fileExtension == "swift", "classification still sees the extension")
    }

    @Test("a patch names every file it adds, updates, deletes or moves")
    func applyPatch() {
        let patch = """
            *** Begin Patch
            *** Update File: src/app.swift
            @@
            -old
            +new
            *** Add File: docs/notes.md
            +hello
            *** Delete File: old.txt
            *** Update File: a.txt
            *** Move to: b.txt
            *** End Patch
            """
        let expected = ["src/app.swift", "docs/notes.md", "old.txt", "a.txt", "b.txt"]
        #expect(summary(tool: "apply_patch", input: ["input": patch]).writtenPaths == expected)
        #expect(summary(tool: "apply_patch", input: ["patch": patch]).writtenPaths == expected)
        #expect(summary(tool: "apply_patch", input: ["other": 1]).writtenPaths.isEmpty, "another shape names nothing")
    }

    @Test("empty and absurdly long paths are dropped, and one event names a hundred files at most")
    func bounded() {
        #expect(summary(tool: "Write", input: ["file_path": ""]).writtenPaths.isEmpty)
        let long = "/" + String(repeating: "x", count: 5000)
        #expect(summary(tool: "Write", input: ["file_path": long]).writtenPaths.isEmpty)
        let patch = (0..<300).map { "*** Add File: f\($0).txt" }.joined(separator: "\n")
        #expect(summary(tool: "apply_patch", input: ["input": patch]).writtenPaths.count == 100)
    }

    @Test("the documented edit payload names its file through the adapter")
    func fixture() throws {
        let url = try #require(
            Bundle.module.url(
                forResource: "PreToolUse.edit", withExtension: "json",
                subdirectory: "Fixtures/hooks/claude-code/2.1.339-docs"))
        let raw = RawHookEvent(
            agent: .claudeCode, event: "PreToolUse", payload: try Data(contentsOf: url), receivedAt: Date())
        guard case .toolWillRun(let name, let input, _)? = ClaudeCodeAdapter().normalize(raw).first else {
            Issue.record("the payload did not become a tool event")
            return
        }
        #expect(name == "Edit")
        #expect(input.writtenPaths == ["/home/user/my-project/src/checkout/Handler.test.TS"])
    }
}
