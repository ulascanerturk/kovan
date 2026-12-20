import KovanCore
import Testing

@testable import KovanUI

@Suite("Approval card content")
struct ApprovalCardContentTests {
    private func request(_ command: String?, summary: String = "first", truncated: Bool = false) -> ApprovalRequest {
        var call = ToolCall.make(kind: .shell, command: command)
        call.isTruncated = truncated
        return ApprovalRequest(id: "r", toolName: "Bash", command: summary, call: call)
    }

    @Test("a multi-line command is shown whole and counted")
    func multiline() {
        let content = ApprovalCardContent(request("a\nb\nc\n", summary: "a"))
        #expect(content.text == "a\nb\nc\n")
        #expect(content.lineCount == 3)
        #expect(content.captions == [.lines(3)])
        #expect(!ApprovalCardContent.Caption.lines(3).isWarning)
    }

    @Test("a one-line command has no caption")
    func singleLine() {
        let content = ApprovalCardContent(request("swift test"))
        #expect(content.text == "swift test")
        #expect(content.lineCount == 1)
        #expect(content.captions.isEmpty)
    }

    @Test("a cut command warns, and also counts its lines")
    func truncated() {
        let content = ApprovalCardContent(request("a\nb", truncated: true))
        #expect(content.captions == [.truncated, .lines(2)])
        #expect(ApprovalCardContent.Caption.truncated.isWarning)
    }

    @Test("an unstructured request shows its summary and warns")
    func unstructured() {
        let content = ApprovalCardContent(ApprovalRequest(id: "r", toolName: "Bash", command: "ls -la"))
        #expect(content.text == "ls -la")
        #expect(content.captions == [.unstructured])
        #expect(ApprovalCardContent.Caption.unstructured.isWarning)
    }

    @Test("a call without command text falls back to the summary")
    func noCommandText() {
        let call = ToolCall.make(kind: .edit, command: nil, paths: ["/a"])
        let content = ApprovalCardContent(ApprovalRequest(id: "r", toolName: "Edit", command: "Edit a", call: call))
        #expect(content.text == "Edit a")
        #expect(content.captions.isEmpty)
    }

    @Test("every caption has a Turkish and an English text")
    func captionsLocalized() {
        for key in ["approval.card.lines", "approval.card.truncated", "approval.card.unstructured"] {
            for language in ["tr", "en"] {
                #expect(Strings.text(key, language: language) != key)
            }
        }
    }

    @Test("a transcript summary of a multi-line request stays on one line")
    @MainActor
    func summaryOneLine() {
        let request = request("echo one\necho two\necho three", summary: "echo one")
        let summary = AppModel.summary(of: request)
        #expect(!summary.contains("\n"))
        #expect(summary == "Bash · echo one")
    }
}
