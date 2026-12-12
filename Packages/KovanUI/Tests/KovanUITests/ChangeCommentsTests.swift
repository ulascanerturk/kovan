import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Comments on changes", .timeLimit(.minutes(1)))
@MainActor
struct ChangeCommentsTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests/checkout")
    private let paste = "\u{1b}[200~"
    private let pasteEnd = "\u{1b}[201~"

    private func line(_ kind: ChangeLine.Kind, _ old: Int?, _ new: Int?, _ text: String) -> ChangeLine {
        ChangeLine(kind: kind, oldNumber: old, newNumber: new, text: text)
    }

    private var removed: ChangeLine { line(.removed, 39, nil, "  if (!card.cvv) throw new PaymentError('cvv')") }
    private var added: ChangeLine { line(.added, nil, 39, "  await this.validator.validate(card)") }
    private var file: ChangedFile {
        ChangedFile(
            path: "src/checkout/handler.ts", status: .modified,
            hunks: [ChangeHunk(oldStart: 38, oldCount: 2, newStart: 38, newCount: 2, lines: [removed, added])])
    }

    // MARK: The prompt

    @Test("the prompt lists the comments by file and line, with where they are, a quote and the text")
    func prompt() {
        let comments = [
            ChangeComment(path: "src/z.ts", line: line(.context, 3, 4, "keep()"), text: "Rename this."),
            ChangeComment(path: "src/a.ts", line: line(.added, nil, 12, "  added()"), text: "Why here?\nAnd test it."),
            ChangeComment(path: "src/a.ts", line: line(.removed, 7, nil, "removed()"), text: "Keep this check."),
        ]
        let text = ChangesPresentation.reviewPrompt(for: comments, language: "en")
        #expect(
            text == """
                I have review comments on these changes; address each of them:

                1. src/a.ts, line 7 (removed)
                   > removed()
                   Keep this check.

                2. src/a.ts, line 12 (added)
                   > added()
                   Why here?
                   And test it.

                3. src/z.ts, line 4 (unchanged)
                   > keep()
                   Rename this.
                """)
        #expect(ChangesPresentation.reviewPrompt(for: comments, language: "tr").hasPrefix("Şu değişiklikler için"))
        #expect(ChangesPresentation.reviewPrompt(for: comments, language: "tr").contains("satır 7 (silinen)"))
    }

    @Test("a long quote is cut, an empty one left out")
    func quotes() {
        let long = line(.added, nil, 1, String(repeating: "x", count: 300))
        let blank = line(.added, nil, 2, "   ")
        let text = ChangesPresentation.reviewPrompt(
            for: [ChangeComment(path: "f", line: long, text: "a"), ChangeComment(path: "f", line: blank, text: "b")],
            language: "en")
        #expect(text.contains("> " + String(repeating: "x", count: ChangesPresentation.quoteLimit) + "…"))
        #expect(text.components(separatedBy: "> ").count == 2, "one quote only")
    }

    @Test("comments whose line or file is gone since are found")
    func orphans() {
        let kept = ChangeComment(path: file.path, line: removed, text: "kept")
        let moved = ChangeComment(path: file.path, line: line(.added, nil, 90, "gone"), text: "moved")
        let detached = ChangeComment(path: "old/file.ts", line: removed, text: "detached")
        let all = [kept, moved, detached]
        #expect(ChangesPresentation.orphans(in: file, among: all).map(\.text) == ["moved"])
        let snapshot = WorkingTreeSnapshot(root: home, files: [file])
        #expect(ChangesPresentation.detached(from: snapshot, among: all).map(\.text) == ["detached"])
        #expect(ChangesPresentation.comments(on: removed, of: file.path, among: all).map(\.text) == ["kept"])
    }

    // MARK: Typing into the terminal

    @Test("the prompt loses every control character but line ends and tabs, and its CRLF")
    func sanitized() {
        let dirty = "  first\r\nsecond\rthird\t\u{1b}[201~\u{07}end\u{0}  \n"
        #expect(PromptInjection.sanitized(dirty) == "first\nsecond\nthird\t[201~end")
    }

    @Test("with bracketed paste the lines stay; without it they become one line")
    func bytes() {
        let bracketed = PromptInjection.bytes(for: "one\ntwo") {
            Array("\u{1b}[200~".utf8) + Array($0.utf8) + Array("\u{1b}[201~".utf8)
        }
        #expect(String(bytes: bracketed, encoding: .utf8) == "\u{1b}[200~one\ntwo\u{1b}[201~")
        let plain = PromptInjection.bytes(for: "one\n\n  two  \nthree") { Array($0.utf8) }
        #expect(String(bytes: plain, encoding: .utf8) == "one two three")
    }

    // MARK: Sending

    private struct Setup {
        let fixture: StoreFixture
        let session: SessionID
        var model: AppModel { fixture.model }
        var process: FakeProcess { fixture.host.processes[0] }
        var typed: String { String(bytes: process.written, encoding: .utf8) ?? "" }
    }

    private func setUp(agent: Bool = true) async throws -> Setup {
        let fixture = StoreFixture()
        fixture.model.workingTrees = FakeWorkingTrees()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id: SessionID
        if agent {
            let profile = AccountProfile(
                id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "account.teal",
                provider: .anthropic, agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/w"))
            fixture.model.accounts.replaceAll([profile])
            id = try await fixture.model.sessions.openAgent(profile: profile, model: nil, in: group, cwd: home)
            fixture.model.sessions.apply(
                .sessionStarted(agentSessionID: "abc", model: nil, source: .startup), from: .claudeCode, to: id)
        } else {
            id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        }
        fixture.model.toggleChanges()
        return Setup(fixture: fixture, session: id)
    }

    private func comment(_ text: String, on line: ChangeLine, _ setup: Setup) {
        setup.model.changes.beginComment(on: line, of: file, in: setup.session)
        setup.model.changes.setDraftText(text, in: setup.session)
        setup.model.changes.commitDraft(in: setup.session)
    }

    @Test("comments are written, changed and removed; an empty draft keeps nothing")
    func editing() async throws {
        let setup = try await setUp()
        let store = setup.model.changes
        let pane = try #require(store.panes[setup.session])

        comment("  Keep this check.  ", on: removed, setup)
        comment("   ", on: added, setup)
        #expect(pane.comments.map(\.text) == ["Keep this check."])
        #expect(pane.draft == nil)
        let first = try #require(pane.comments.first)
        #expect(first.lineID == removed.id && first.quote == removed.text && first.kind == .removed)

        store.editComment(first.id, in: setup.session)
        #expect(pane.draft?.text == "Keep this check." && pane.draft?.editing == first.id)
        store.setDraftText("Keep it, please.", in: setup.session)
        // Opening another line keeps what was in the field.
        store.beginComment(on: added, of: file, in: setup.session)
        #expect(pane.comments.map(\.text) == ["Keep it, please."])
        #expect(pane.draft?.line == added)
        store.cancelDraft(in: setup.session)
        #expect(pane.draft == nil && pane.comments.count == 1)

        // Emptying a comment removes it.
        store.editComment(first.id, in: setup.session)
        store.setDraftText("", in: setup.session)
        store.commitDraft(in: setup.session)
        #expect(pane.comments.isEmpty)

        comment("a", on: removed, setup)
        comment("b", on: added, setup)
        store.removeComment(pane.comments[0].id, in: setup.session)
        #expect(pane.comments.map(\.text) == ["b"])
        store.clearComments(in: setup.session)
        #expect(pane.comments.isEmpty)
    }

    @Test("at the agent's prompt the comments are pasted, Enter follows, and they leave the pane")
    func sendsAtPrompt() async throws {
        let setup = try await setUp()
        comment("Keep this check.", on: removed, setup)
        // The field still open counts too.
        setup.model.changes.beginComment(on: added, of: file, in: setup.session)
        setup.model.changes.setDraftText("And test it.", in: setup.session)
        #expect(setup.model.canSendComments(of: setup.session))

        setup.model.sendComments(of: setup.session)
        let pane = try #require(setup.model.changes.panes[setup.session])
        #expect(pane.comments.isEmpty && pane.draft == nil && !pane.commentsAreQueued)
        #expect(setup.typed.hasPrefix(paste))
        #expect(setup.typed.contains("Keep this check."))
        #expect(setup.typed.contains("And test it."))
        #expect(setup.typed.hasSuffix(pasteEnd), "Enter comes a moment later")
        #expect(await eventually { setup.typed.hasSuffix(pasteEnd + "\r") })
        #expect(setup.model.lastError == nil)
    }

    @Test("during a turn the comments wait, cannot be changed, and are typed when the turn ends")
    func queuesDuringTurn() async throws {
        let setup = try await setUp()
        setup.model.sessions.apply(.promptSubmitted(text: "work"), from: .claudeCode, to: setup.session)
        comment("Keep this check.", on: removed, setup)

        setup.model.sendComments(of: setup.session)
        let pane = try #require(setup.model.changes.panes[setup.session])
        #expect(pane.commentsAreQueued)
        #expect(pane.comments.count == 1, "still shown while waiting")
        #expect(setup.process.written.isEmpty)
        #expect(setup.model.sessions.sessions[setup.session]?.pendingPrompt?.contains("Keep this check.") == true)
        #expect(!setup.model.canSendComments(of: setup.session))

        // Waiting comments are not changed.
        setup.model.changes.beginComment(on: added, of: file, in: setup.session)
        setup.model.changes.removeComment(pane.comments[0].id, in: setup.session)
        #expect(pane.draft == nil && pane.comments.count == 1)

        setup.model.sessions.apply(.turnCompleted, from: .claudeCode, to: setup.session)
        #expect(setup.typed.contains("Keep this check."))
        #expect(pane.comments.isEmpty && !pane.commentsAreQueued)
        #expect(setup.model.sessions.sessions[setup.session]?.pendingPrompt == nil)
        #expect(await eventually { setup.typed.hasSuffix("\r") })
    }

    @Test("waiting comments can be taken back; nothing is typed when the turn ends")
    func takesBack() async throws {
        let setup = try await setUp()
        setup.model.sessions.apply(.promptSubmitted(text: "work"), from: .claudeCode, to: setup.session)
        comment("Keep this check.", on: removed, setup)
        setup.model.sendComments(of: setup.session)

        setup.model.cancelQueuedComments(of: setup.session)
        let pane = try #require(setup.model.changes.panes[setup.session])
        #expect(!pane.commentsAreQueued && pane.comments.count == 1)
        setup.model.sessions.apply(.turnCompleted, from: .claudeCode, to: setup.session)
        #expect(setup.process.written.isEmpty)
    }

    @Test("when the agent's process ends, waiting comments become editable again")
    func dropsWithProcess() async throws {
        let setup = try await setUp()
        setup.model.sessions.apply(.promptSubmitted(text: "work"), from: .claudeCode, to: setup.session)
        comment("Keep this check.", on: removed, setup)
        setup.model.sendComments(of: setup.session)

        setup.fixture.host.exit(0, .exited(code: 0))
        let pane = try #require(setup.model.changes.panes[setup.session])
        #expect(await eventually { !pane.commentsAreQueued })
        #expect(pane.comments.count == 1)
        #expect(setup.model.sessions.sessions[setup.session]?.pendingPrompt == nil)
        #expect(!setup.model.canSendComments(of: setup.session))
    }

    @Test("a plain shell takes no prompt; the comments stay")
    func shell() async throws {
        let setup = try await setUp(agent: false)
        comment("Keep this check.", on: removed, setup)
        #expect(!setup.model.sessions.canSendPrompt(to: setup.session))
        #expect(!setup.model.canSendComments(of: setup.session))
        setup.model.sendComments(of: setup.session)
        #expect(setup.process.written.isEmpty)
        #expect(setup.model.changes.panes[setup.session]?.comments.count == 1)
        #expect(throws: SessionError.noAgentForPrompt) {
            try setup.model.sessions.sendPrompt("hello", to: setup.session)
        }
    }

    @Test("a second prompt handed over while one waits joins it")
    func joinsWaiting() async throws {
        let setup = try await setUp()
        setup.model.sessions.apply(.promptSubmitted(text: "work"), from: .claudeCode, to: setup.session)
        #expect(try setup.model.sessions.sendPrompt("first", to: setup.session) == .queued)
        #expect(try setup.model.sessions.sendPrompt("second", to: setup.session) == .queued)
        #expect(setup.model.sessions.sessions[setup.session]?.pendingPrompt == "first\n\nsecond")
        #expect(throws: SessionError.noAgentForPrompt) {
            try setup.model.sessions.sendPrompt(" \u{1b} ", to: setup.session)
        }
    }
}
