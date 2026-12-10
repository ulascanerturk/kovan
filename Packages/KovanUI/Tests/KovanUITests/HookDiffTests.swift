import Testing

@testable import KovanUI

@Suite("Hook diff")
struct HookDiffTests {
    @Test("a new file is all additions")
    func newFile() {
        let lines = HookDiff.lines(before: nil, after: "{\n  \"a\" : 1\n}\n")
        #expect(lines.map(\.kind) == [.added, .added, .added])
        #expect(lines.map(\.text) == ["{", "  \"a\" : 1", "}"])
    }

    @Test("identical text has no changes")
    func unchanged() {
        let lines = HookDiff.lines(before: "a\nb\n", after: "a\nb\n")
        #expect(!HookDiff.hasChanges(lines))
        #expect(lines.isEmpty)
    }

    @Test("a changed line is shown as a removal and an addition with context around it")
    func changedLine() {
        let before = (1...9).map { "line \($0)" }.joined(separator: "\n") + "\n"
        let after = before.replacingOccurrences(of: "line 5", with: "line five")
        let lines = HookDiff.lines(before: before, after: after, context: 2)
        #expect(
            lines.map(\.text) == ["line 3", "line 4", "line 5", "line five", "line 6", "line 7"])
        #expect(lines.map(\.kind) == [.context, .context, .removed, .added, .context, .context])
    }

    @Test("distant changes are separated by a gap")
    func gap() {
        let before = (1...20).map { "l\($0)" }.joined(separator: "\n") + "\n"
        let after = before.replacingOccurrences(of: "l2\n", with: "L2\n").replacingOccurrences(
            of: "l19\n", with: "L19\n")
        let lines = HookDiff.lines(before: before, after: after, context: 1)
        #expect(lines.contains { $0.kind == .gap })
        #expect(lines.filter { $0.kind == .added }.map(\.text) == ["L2", "L19"])
        #expect(lines.filter { $0.kind == .removed }.map(\.text) == ["l2", "l19"])
    }

    @Test("lines that were only added keep the user's own lines as context")
    func addedBlock() {
        let lines = HookDiff.lines(before: "{\n  \"x\" : 1\n}\n", after: "{\n  \"hooks\" : {},\n  \"x\" : 1\n}\n")
        #expect(lines.filter { $0.kind == .added }.map(\.text) == ["  \"hooks\" : {},"])
        #expect(!lines.contains { $0.kind == .removed })
    }
}
