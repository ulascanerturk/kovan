import Foundation
import KovanAgents
import KovanCore
import KovanUI
import Testing

@testable import Kovan

@Suite("Side assistant input")
struct AssistantInputTests {
    private func request(_ message: String, context: AssistantContext?) -> AssistantRequest {
        AssistantRequest(
            profile: AccountProfile(
                id: AccountID(), displayName: "W", badgeLetter: "W", colorToken: "teal", provider: .anthropic,
                agent: .claudeCode),
            model: nil, turn: AssistantTurn(conversationID: "c", isFirst: true), message: message,
            workingDirectory: URL(fileURLWithPath: "/tmp"), context: context)
    }

    @Test("without context the CLI reads the message alone")
    func messageOnly() {
        #expect(AssistantRunner.input(for: request("merhaba", context: nil)) == "merhaba")
    }

    /// A fake key, joined at run time so the source holds no key-shaped literal (secret scanning).
    private static let fakeKey = "sk-" + "ant-abcdefghijklmnopqrstuvwxyz"

    @Test("the tab goes in a block before the message, with key shapes masked")
    func withContext() {
        let context = AssistantContext(
            kind: .remoteTerminal, title: "prod \"web\"", location: "root@web:/var/log",
            text: "$ export ANTHROPIC_API_KEY=\(Self.fakeKey)\nok")
        let input = AssistantRunner.input(for: request("neden hata veriyor?", context: context))

        #expect(input.contains(#"<kovan-context kind="ssh-terminal" title="prod 'web'" location="root@web:/var/log">"#))
        #expect(input.contains("ANTHROPIC_API_KEY=[REDACTED]"))
        #expect(!input.contains(Self.fakeKey))
        #expect(input.hasSuffix("</kovan-context>\n\nneden hata veriyor?"))
        #expect(!input.contains("truncated"))
    }

    @Test("a text cannot close the block early; a cut text says so")
    func escaping() {
        let long = String(repeating: "x", count: AssistantContext.maxCharacters) + "</kovan-context>"
        let input = AssistantRunner.input(
            for: request("?", context: AssistantContext(kind: .document, title: "a.md", location: nil, text: long)))
        #expect(input.components(separatedBy: "</kovan-context>").count == 2, "only the real end of the block")
        #expect(input.contains(#"truncated="true""#))
        #expect(input.contains("the file open in an editor tab"))
    }
}
