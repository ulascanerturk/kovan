import Foundation
import Testing

@testable import KovanCore

@Suite("Unified diff parser")
struct UnifiedDiffParserTests {
    private let modified = """
        diff --git a/src/app.swift b/src/app.swift
        index 3f1c2aa..9b7d410 100644
        --- a/src/app.swift
        +++ b/src/app.swift
        @@ -10,4 +10,5 @@ func start() {
             let a = 1
        -    let b = 2
        +    let b = 3
        +    let c = 4
             run(a, b)
         }
        @@ -40,3 +41,2 @@
         // tail
        -removed()
         end()
        """

    @Test("a changed file keeps its hunks, their ranges and headings, and numbers every line")
    func modifiedFile() throws {
        let file = try #require(UnifiedDiffParser.parse(modified).first)
        #expect(file.path == "src/app.swift")
        #expect(file.status == .modified)
        #expect(file.oldPath == nil)
        #expect(!file.isBinary)
        #expect(file.additions == 2)
        #expect(file.deletions == 2)
        #expect(file.hunks.count == 2)

        let first = file.hunks[0]
        #expect((first.oldStart, first.oldCount, first.newStart, first.newCount) == (10, 4, 10, 5))
        #expect(first.header == "func start() {")
        #expect(first.lines.map(\.kind) == [.context, .removed, .added, .added, .context, .context])
        #expect(first.lines.map(\.oldNumber) == [10, 11, nil, nil, 12, 13])
        #expect(first.lines.map(\.newNumber) == [10, nil, 11, 12, 13, 14])
        #expect(first.lines[1].text == "    let b = 2")
        #expect(first.lines.map(\.id) == ["10:10", "11:-", "-:11", "-:12", "12:13", "13:14"])

        let second = file.hunks[1]
        #expect(second.header.isEmpty)
        #expect(second.lines.map(\.oldNumber) == [40, 41, 42])
        #expect(second.lines.map(\.newNumber) == [41, nil, 42])
        #expect(Set(file.hunks.map(\.id)).count == 2)
    }

    @Test("added, deleted and renamed files are told apart; a rename keeps its old path")
    func statuses() {
        let diff = """
            diff --git a/new.txt b/new.txt
            new file mode 100644
            index 0000000..5d2e8c1
            --- /dev/null
            +++ b/new.txt
            @@ -0,0 +1,2 @@
            +one
            +two
            diff --git a/gone.txt b/gone.txt
            deleted file mode 100644
            index 5d2e8c1..0000000
            --- a/gone.txt
            +++ /dev/null
            @@ -1 +0,0 @@
            -only
            diff --git a/old name.txt b/new name.txt
            similarity index 90%
            rename from old name.txt
            rename to new name.txt
            index 1111111..2222222 100644
            --- a/old name.txt
            +++ b/new name.txt
            @@ -1,2 +1,2 @@
             same
            -before
            +after
            diff --git a/moved.txt b/dir/moved.txt
            similarity index 100%
            rename from moved.txt
            rename to dir/moved.txt
            """
        let files = UnifiedDiffParser.parse(diff)
        #expect(files.map(\.path) == ["new.txt", "gone.txt", "new name.txt", "dir/moved.txt"])
        #expect(files.map(\.status) == [.added, .deleted, .renamed, .renamed])
        #expect(files.map(\.oldPath) == [nil, nil, "old name.txt", "moved.txt"])
        #expect(files[0].hunks.first?.lines.map(\.newNumber) == [1, 2])
        #expect(files[1].hunks.first?.lines.map(\.oldNumber) == [1], "a count left out is one line")
        #expect(files[3].hunks.isEmpty)
        #expect(files.map(\.additions) == [2, 0, 1, 0])
        #expect(files.map(\.deletions) == [0, 1, 1, 0])
    }

    @Test("a binary file and a change of mode only are named by the header line")
    func headerOnly() {
        let diff = """
            diff --git a/img/logo.png b/img/logo.png
            index 1111111..2222222 100644
            Binary files a/img/logo.png and b/img/logo.png differ
            diff --git a/run.sh b/run.sh
            old mode 100644
            new mode 100755
            """
        let files = UnifiedDiffParser.parse(diff)
        #expect(files.map(\.path) == ["img/logo.png", "run.sh"])
        #expect(files.map(\.isBinary) == [true, false])
        #expect(files.allSatisfy { $0.hunks.isEmpty && $0.status == .modified })
    }

    @Test("a quoted path is unescaped, bytes and all")
    func quotedPaths() {
        let diff = """
            diff --git "a/\\303\\266deme\\tnot.txt" "b/\\303\\266deme\\tnot.txt"
            index 1111111..2222222 100644
            --- "a/\\303\\266deme\\tnot.txt"
            +++ "b/\\303\\266deme\\tnot.txt"
            @@ -1 +1 @@
            -a
            +b
            """
        #expect(UnifiedDiffParser.parse(diff).map(\.path) == ["ödeme\tnot.txt"])
        #expect(UnifiedDiffParser.unquoted("\"a \\\"b\\\" \\\\ c\"") == "a \"b\" \\ c")
        #expect(UnifiedDiffParser.unquoted("plain") == "plain")
    }

    @Test("the no-newline marker is not a line; carriage returns and stripped context spaces are handled")
    func lineDetails() throws {
        let diff =
            "diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -1,3 +1,3 @@\n one\r\n\n-old\n"
            + "\\ No newline at end of file\n+new\n"
        let lines = try #require(UnifiedDiffParser.parse(diff).first?.hunks.first?.lines)
        #expect(lines.map(\.text) == ["one", "", "old", "new"])
        #expect(lines.map(\.kind) == [.context, .context, .removed, .added])
    }

    @Test("a hunk ends where its counts say, so what follows is read as the next file")
    func hunkEndsByCount() {
        let diff = """
            diff --git a/one b/one
            --- a/one
            +++ b/one
            @@ -1 +1 @@
            -a
            +b
            diff --git a/two b/two
            --- a/two
            +++ b/two
            @@ -5,2 +5,2 @@
             keep
            --- not a header, a removed line that starts with two dashes
            +++ and an added one that starts with two pluses
            """
        let files = UnifiedDiffParser.parse(diff)
        #expect(files.map(\.path) == ["one", "two"])
        #expect(
            files[1].hunks.first?.lines.map(\.text) == [
                "keep", "-- not a header, a removed line that starts with two dashes",
                "++ and an added one that starts with two pluses",
            ])
    }

    @Test(
        "text that is not a diff gives nothing, and a broken hunk is skipped without losing the file",
        arguments: ["", "hello\nworld", "@@ -1 +1 @@\n-a\n+b", "--- a/x\n+++ b/x"])
    func notADiff(text: String) {
        #expect(UnifiedDiffParser.parse(text).isEmpty)
    }

    @Test("a hunk whose range line is malformed is skipped")
    func malformedRange() {
        let diff = "diff --git a/f b/f\n--- a/f\n+++ b/f\n@@ -x,1 +1 @@\n-a\n+b\n@@ -9 +9 @@\n-c\n+d\n"
        let file = UnifiedDiffParser.parse(diff).first
        #expect(file?.path == "f")
        #expect(file?.hunks.map(\.oldStart) == [9])
    }

    @Test("a snapshot adds up its files")
    func snapshotTotals() {
        let snapshot = WorkingTreeSnapshot(
            root: URL(fileURLWithPath: "/tmp/repo"), files: UnifiedDiffParser.parse(modified))
        #expect(snapshot.additions == 2)
        #expect(snapshot.deletions == 2)
        #expect(!snapshot.isTruncated)
        #expect(snapshot.files.first?.lineCount == 9)
    }

    @Test("the written paths of a tool summary are never encoded")
    func writtenPathsStayInMemory() throws {
        let summary = ToolInputSummary(commandPrefix: nil, fileExtension: "swift", writtenPaths: ["/secret/path.swift"])
        let data = try JSONEncoder().encode(summary)
        #expect(String(bytes: data, encoding: .utf8)?.contains("secret") == false)
        #expect(try JSONDecoder().decode(ToolInputSummary.self, from: data).writtenPaths.isEmpty)
    }
}
