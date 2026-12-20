import AppKit
import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// The autopilot's rules screen: removing, re-approving, protected paths, the rule set, closing, and agreement with
/// the evaluator.
@Suite("Autopilot rules screen: editing", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotRulesScreenEditTests: RulesScreenHarness {
    let window = AutopilotFixture()
    let screen: AutopilotRulesScreenModel
    let group: GroupID

    init() {
        screen = AutopilotRulesScreenModel(app: window.model)
        group = window.group
    }

    // MARK: Remove, sandbox option

    @Test("a line is removed and its sandbox option set by its text, whatever its place in the list")
    func removeAndSandbox() async throws {
        _ = try await project()
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(
                ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: "a"), ApprovedCommand(text: "b")],
                extraProtectedPaths: ["x"]), for: group)
        await open()

        screen.setSandboxEscape(true, for: "b")
        #expect(rules.commands.map(\.allowsSandboxEscape) == [false, true])
        // The list changes under the screen: "a" is gone, a new line is first.
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(
                ruleSet: .safeDevelopment,
                commands: [ApprovedCommand(text: "c"), ApprovedCommand(text: "b", allowsSandboxEscape: true)],
                extraProtectedPaths: ["x"]), for: group)
        screen.setSandboxEscape(false, for: "b")
        #expect(rules.commands.map(\.text) == ["c", "b"])
        #expect(rules.commands.map(\.allowsSandboxEscape) == [false, false])

        screen.removeCommand("c")
        #expect(rules.commands.map(\.text) == ["b"])
        #expect(rules.extraProtectedPaths == ["x"], "the rest of the rules stays")
        #expect(rules.ruleSet == .safeDevelopment)
    }

    // MARK: Re-approval

    @Test("re-approving, when the file changed again after the screen looked, records nothing and says so")
    func reapproveStale() async throws {
        _ = try await project()
        let path = "\(root)/api/scripts/test.sh"
        let shown = old("1")
        let newer = old("2")
        window.disk.setDigest(shown, for: path)
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(
                ruleSet: .safeDevelopment,
                commands: [ApprovedCommand(text: "sh scripts/test.sh", scriptDigests: ["scripts/test.sh": old()])]),
            for: group)
        await open()
        #expect(files(of: "sh scripts/test.sh")?.map(\.state) == [.changed(current: shown)])
        let command = try #require(rules.commands.first)
        #expect(screen.canReapprove(command))

        window.disk.setDigest(newer, for: path)  // the file changed again after the screen looked
        #expect(await screen.reapprove(command.text) == false)

        #expect(rules.commands.first?.scriptDigests == ["scripts/test.sh": old()], "nothing was recorded")
        #expect(screen.hasStaleNotice(command))
        #expect(await eventually { files(of: "sh scripts/test.sh")?.map(\.state) == [.changed(current: newer)] })
        // The next approval, of what is now shown, goes through and clears the notice.
        #expect(await screen.reapprove(command.text))
        #expect(rules.commands.first?.scriptDigests == ["scripts/test.sh": newer])
        #expect(!screen.hasStaleNotice(command))
    }

    @Test("re-approving keeps unchanged files, records unrecorded ones and drops a missing one")
    func reapproveMixed() async throws {
        _ = try await project()
        let same = old("5")
        let fresh = old("6")
        window.disk.setDigest(same, for: "\(root)/api/scripts/same.sh")
        window.disk.setDigest(fresh, for: "\(root)/api/scripts/fresh.sh")
        window.disk.remove("\(root)/api/scripts/gone.sh")
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(
                ruleSet: .safeDevelopment,
                commands: [
                    ApprovedCommand(
                        text: "sh scripts/same.sh scripts/fresh.sh scripts/gone.sh",
                        scriptDigests: ["scripts/same.sh": same, "scripts/gone.sh": old("7")])
                ]), for: group)
        await open()
        let states = try #require(files(of: "sh scripts/same.sh scripts/fresh.sh scripts/gone.sh"))
        #expect(
            states.map(\.state) == [.missing, .unchanged, .unrecorded(current: fresh)],
            "recorded keys sorted, then the unrecorded")

        #expect(await screen.reapprove("sh scripts/same.sh scripts/fresh.sh scripts/gone.sh"))

        #expect(rules.commands.first?.scriptDigests == ["scripts/same.sh": same, "scripts/fresh.sh": fresh])
    }

    @Test("a file that cannot be checked, or statuses that are not loaded, block re-approval")
    func reapproveUnavailable() async throws {
        _ = try await project()
        window.disk.setUnreadable("\(root)/api/scripts/big.sh")
        let command = ApprovedCommand(
            text: "sh scripts/test.sh scripts/big.sh", scriptDigests: ["scripts/test.sh": old("9")])
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [command]), for: group)
        window.disk.hold()
        let opening = screen.present(group: group)
        #expect(await eventually { window.disk.isBlocked })
        #expect(screen.filesState(of: command) == .loading)
        #expect(!screen.canReapprove(command))
        #expect(await screen.reapprove(command.text) == false)
        window.disk.release()
        await opening.value

        let states = try #require(files(of: command.text)?.map(\.state))
        #expect(states.contains(.unusable))
        #expect(!screen.canReapprove(command))
        #expect(await screen.reapprove(command.text) == false)
        #expect(rules.commands == [command], "nothing was written")
    }

    // MARK: Protected paths

    @Test("every reason a protected path is refused")
    func pathIssues() async throws {
        _ = try await project()
        await open()
        let cases: [(String, AutopilotRulesEditing.ProtectedPathIssue)] = [
            ("", .empty), ("a*", .pattern), ("~/x", .homeRelative), (" a", .surroundingWhitespace),
            ("a\u{200B}b", .invisibleCharacter), ("/etc", .absolute), ("../x", .outsideProject),
        ]
        for (text, issue) in cases {
            screen.pathDraft = text
            #expect(screen.addProtectedPath() == false)
            #expect(screen.pathIssue == issue, "\(issue)")
        }
        screen.pathDraft = "config"
        #expect(screen.addProtectedPath())
        screen.pathDraft = "./config/"
        #expect(screen.addProtectedPath() == false)
        #expect(screen.pathIssue == .duplicate)
        screen.pathDraft = "x"
        #expect(screen.pathIssue == nil, "editing the draft clears the message")
        #expect(rules.extraProtectedPaths == ["config"])
        for issue in [AutopilotRulesEditing.ProtectedPathIssue.empty, .pattern, .duplicate] {
            #expect(Strings.text(issue.messageKey) != issue.messageKey)
        }
    }

    @Test("a path is stored normalised, `.` is accepted and flagged, and entries are removed by value")
    func pathStored() async throws {
        _ = try await project()
        await open()
        screen.pathDraft = "./a//b/"
        #expect(screen.addProtectedPath())
        screen.pathDraft = "."
        #expect(screen.addProtectedPath())
        #expect(rules.extraProtectedPaths == ["a/b", "."])
        #expect(screen.pathDraft.isEmpty)
        #expect(!screen.protectsEverything("a/b"))
        #expect(screen.protectsEverything("."))
        #expect(screen.protectsEverything(""), "a stored empty entry is flagged too")

        screen.removeProtectedPath("a/b")
        #expect(rules.extraProtectedPaths == ["."])
    }

    // MARK: Rule set, keys, group

    @Test("the rule set goes through the same question as the menu: unrestricted only after a yes")
    func ruleSet() async throws {
        _ = try await project()
        await open()
        #expect(await screen.setRuleSet(.read))
        #expect(rules.ruleSet == .read)

        #expect(await screen.setRuleSet(.unrestricted) == false, "nobody to ask")
        app.confirmUnrestrictedRules = { _ in false }
        #expect(await screen.setRuleSet(.unrestricted) == false)
        #expect(rules.ruleSet == .read)
        app.confirmUnrestrictedRules = { _ in true }
        #expect(await screen.setRuleSet(.unrestricted))
        #expect(rules.ruleSet == .unrestricted)
        #expect(await screen.setRuleSet(.askOnly))
    }

    @Test("esc closes the screen; no other key is taken")
    func keys() async throws {
        _ = try await project()
        var dismissed = 0
        screen.onDismiss = { dismissed += 1 }
        await open()
        #expect(screen.handleKey(.down) == false)
        #expect(dismissed == 0)
        #expect(screen.handleKey(.escape))
        #expect(dismissed == 1)
        #expect(screen.groupID == nil)
    }

    @Test("a group that is removed while the screen is open closes it")
    func groupRemoved() async throws {
        _ = try await project()
        var dismissed = 0
        screen.onDismiss = { dismissed += 1 }
        await open()
        #expect(screen.groupExists)

        app.workspace.removeGroup(group)
        #expect(!screen.groupExists)
        screen.refreshIfStale()

        #expect(dismissed == 1)
        #expect(screen.groupID == nil)
        screen.removeCommand("x")
        #expect(dismissed == 1, "a closed screen stays closed")
    }

    @Test("a group that does not exist is not opened")
    func unknownGroup() async {
        var dismissed = 0
        screen.onDismiss = { dismissed += 1 }
        await screen.present(group: GroupID()).value
        #expect(dismissed == 1)
        #expect(screen.groupID == nil)
    }

    // MARK: The autopilot agrees

    @Test("a line added on the screen is approved by the autopilot, and asked again once its script changes")
    func roundTrip() async throws {
        let api = try await project()
        await open()
        #expect(await screen.setRuleSet(.safeDevelopment))
        screen.commandDraft = "./scripts/test.sh"
        #expect(await screen.addCommand())

        let request = ApprovalRequest(
            id: "r1", toolName: "Bash", command: "./scripts/test.sh",
            call: .make(kind: .shell, command: "./scripts/test.sh", workingDirectory: "\(root)/api"))
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)

        let allowed = await app.autopilotVerdict(for: api)
        #expect(allowed?.verdict == .allow(.listedCommand))

        window.disk.setDigest("sha256:" + String(repeating: "d", count: 64), for: "\(root)/api/scripts/test.sh")
        let changed = await app.autopilotVerdict(for: api)
        #expect(changed?.verdict == .ask(.scriptChanged))

        await screen.refresh().value
        let command = try #require(rules.commands.first)
        #expect(screen.canReapprove(command))
        #expect(await screen.reapprove(command.text))
        let again = await app.autopilotVerdict(for: api)
        #expect(again?.verdict == .allow(.listedCommand))
    }

    // MARK: Opening, strings

    @Test("the group menu and the palette open the screen for the group")
    func opening() async throws {
        let api = try await project()
        app.sessions.focus(api)
        var opened: [GroupID] = []
        app.onOpenAutopilotRules = { opened.append($0) }

        let controller = SidebarOutlineController(model: app)
        controller.start()
        let row = try #require(
            (0..<controller.outline.numberOfRows).first { row in
                (controller.outline.item(atRow: row) as? SidebarNode)?.item == .group(group)
            })
        let menu = try #require(controller.menu(forRow: row))
        let submenu = try #require(menu.items.first { $0.title == Strings.text("autopilot.rule.menu") }?.submenu)
        #expect(submenu.items.count == AutopilotRuleSet.allCases.count + 2, "four sets, a separator, the editor")
        #expect(submenu.items[AutopilotRuleSet.allCases.count].isSeparatorItem)
        let edit = try #require(submenu.items.last)
        #expect(edit.title == Strings.text("autopilot.rules.menu.edit"))
        _ = edit.target?.perform(edit.action)
        #expect(opened == [group])

        let items = CommandItemSource(app: app).autopilotRuleItems()
        let item = try #require(items.first { $0.action == .command(.editAutopilotRules) })
        #expect(item.title == Strings.text("palette.command.autopilotRules.edit"))
        #expect(item.subtitle == app.activeGroup?.name)
        let palette = PaletteModel(app: app)
        for word in ["autopilot", "otopilot", "kural", "rules"] {
            palette.present(scope: .commands, query: word)
            #expect(palette.sections.flatMap(\.rows).contains { $0.item.id == item.id }, "found by \(word)")
        }
        palette.present(scope: .commands)
        palette.run("command:autopilotRules.edit")
        #expect(opened == [group, group])
    }

    @Test("every string of the screen exists in Turkish and English, and the two differ")
    func catalog() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/KovanUI/Resources/Localizable.xcstrings")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        let strings = try #require(catalog?["strings"] as? [String: Any])
        var keys = strings.keys.filter { $0.hasPrefix("autopilot.rules.") }
        keys += [
            "palette.command.autopilotRules.edit", "autopilot.rule.ask.script-changed",
            PolicyRule.shellExpansion.reasonKey,
        ]
        #expect(keys.count > 40, "the screen's keys were found")
        for key in keys {
            for language in ["tr", "en"] {
                #expect(Strings.text(key, language: language) != key, "\(key) in \(language)")
            }
            #expect(Strings.text(key, language: "tr") != Strings.text(key, language: "en"), Comment(rawValue: key))
        }
        let used =
            [
                AutopilotRulesEditing.CommandIssue.empty, .tooLong, .controlCharacter, .invisibleCharacter, .duplicate,
                .repeatedBlank, .shellExpansion,
            ].map(\.messageKey)
            + [
                AutopilotRulesEditing.ProtectedPathIssue.empty, .pattern, .homeRelative, .surroundingWhitespace,
                .invisibleCharacter, .absolute, .outsideProject, .duplicate,
            ].map(\.messageKey)
            + [
                AutopilotRulesScreenModel.CommandRefusal.noProject, .notAProject, .unusableFiles([]),
                .preflight(.unmatched),
            ].map(\.messageKey)
        for key in used { #expect(strings[key] != nil, Comment(rawValue: "\(key) is missing from the catalog")) }
    }
}
