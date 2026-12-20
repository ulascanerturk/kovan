import Foundation
import Testing

@testable import KovanCore

@Suite("ToolCall and the approval request's structured input")
struct ToolCallTests {
    private let limit = ToolCall.commandByteLimit

    @Test("a command exactly at the cap is kept whole")
    func atCap() {
        let command = String(repeating: "a", count: limit)
        let call = ToolCall.make(kind: .shell, command: command)
        #expect(call.commandText == command)
        #expect(!call.isTruncated)
    }

    @Test("a command over the cap is cut to the cap and marked")
    func overCap() {
        let command = String(repeating: "a", count: limit + 1)
        let call = ToolCall.make(kind: .shell, command: command)
        #expect(call.commandText?.utf8.count == limit)
        #expect(call.isTruncated)
    }

    @Test("a multi-byte character on the boundary is dropped whole, never split")
    func multiByteBoundary() {
        // "ü" takes 2 bytes and would end one byte past the cap; the emoji takes 4.
        let command = String(repeating: "a", count: limit - 1) + "ü" + "tail"
        let call = ToolCall.make(kind: .shell, command: command)
        #expect(call.isTruncated)
        #expect(call.commandText == String(repeating: "a", count: limit - 1))
        let emoji = String(repeating: "a", count: limit - 2) + "😀"
        let cutEmoji = ToolCall.make(kind: .shell, command: emoji)
        #expect(cutEmoji.commandText?.utf8.count == limit - 2)
        #expect(cutEmoji.isTruncated)
    }

    @Test("multiline ignores surrounding whitespace and keeps line breaks")
    func multiline() {
        #expect(ToolCall.make(kind: .shell, command: "ls\n").isMultiline == false)
        let two = ToolCall.make(kind: .shell, command: "a\nb")
        #expect(two.isMultiline)
        #expect(two.commandText == "a\nb")
    }

    @Test("no command leaves commandText nil")
    func noCommand() {
        let call = ToolCall.make(kind: .edit, command: nil, paths: ["/p/a.swift"], workingDirectory: "/p")
        #expect(call.commandText == nil && call.paths == ["/p/a.swift"] && call.workingDirectory == "/p")
    }

    @Test("the structured call is never encoded, and decoding gives nil")
    func callIsNotCoded() throws {
        let secret = "curl -H 'Authorization: Bearer s3cret' https://example.com\necho done"
        let request = ApprovalRequest(
            id: "r", toolName: "Bash", command: "curl -H 'Authorization: Bearer s3cret' https://example.com",
            call: ToolCall.make(kind: .shell, command: secret, paths: ["/etc/hosts"], workingDirectory: "/p"))
        let data = try JSONEncoder().encode(request)
        let json = try #require(String(bytes: data, encoding: .utf8))
        #expect(!json.contains("echo done"))
        #expect(!json.contains("/etc/hosts"))
        #expect(!json.contains("call"))
        let decoded = try JSONDecoder().decode(ApprovalRequest.self, from: data)
        var plain = request
        plain.call = nil
        #expect(decoded == plain)
        #expect(decoded.call == nil)
    }

    @Test("two requests that differ only in their call are different")
    func equalityIncludesCall() {
        let plain = ApprovalRequest(id: "r", toolName: "Bash", command: "ls")
        let withCall = ApprovalRequest(id: "r", toolName: "Bash", command: "ls", call: ToolCall(kind: .shell))
        #expect(plain != withCall)
    }

    @Test("the unrecognised-input flag is off by default and is carried by make")
    func unrecognizedInputFlag() {
        #expect(!ToolCall(kind: .shell).hasUnrecognizedInput)
        #expect(ToolCall.make(kind: .shell, command: "x", hasUnrecognizedInput: true).hasUnrecognizedInput)
        #expect(ToolCall.make(kind: .read, command: nil, hasUnrecognizedInput: true).hasUnrecognizedInput)
        #expect(!ToolCall.make(kind: .shell, command: "x").hasUnrecognizedInput)
    }
}
