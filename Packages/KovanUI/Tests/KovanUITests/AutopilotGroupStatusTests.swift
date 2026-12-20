import AppKit
import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

@Suite("Autopilot: what the sidebar says about a group", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotGroupStatusTests {
    @Test("a held approval shows as waiting for the user while its request waits, and not after")
    func heldApproval() async throws {
        let ap = try await PauseWindow()
        ap.waiting(ap.api)
        await ap.start()
        ap.window.service.queue(ap.window.answer(#"[{"action":"approve","terminal":"T1"}]"#))

        await ap.window.ask("onayla")

        #expect(ap.model.autopilotGroupStatus(ap.first) == .waitingForUser(.ruleSet))
        #expect(ap.model.autopilotGroupStatus(ap.second) == nil)

        // Replaced by another request.
        ap.window.apply(.approvalRequested(ap.request("r2")), to: ap.api)
        #expect(ap.model.autopilotGroupStatus(ap.first) == nil)
    }

    @Test("it is gone when the request is answered, and when the autopilot is off")
    func heldGoes() async throws {
        let ap = try await PauseWindow()
        ap.waiting(ap.api)
        await ap.start()
        ap.window.service.queue(ap.window.answer(#"[{"action":"approve","terminal":"T1"}]"#))
        await ap.window.ask("onayla")
        #expect(ap.model.autopilotGroupStatus(ap.first) == .waitingForUser(.ruleSet))

        ap.window.apply(.turnCompleted, to: ap.api)
        #expect(ap.model.autopilotGroupStatus(ap.first) == nil)

        ap.waiting(ap.api)
        ap.autopilot.held[ap.api] = HeldApproval(request: "r1", rule: .networkTool)
        #expect(ap.model.autopilotGroupStatus(ap.first) == .waitingForUser(.networkTool))
        ap.model.setAutopilot(false)
        #expect(ap.model.autopilotGroupStatus(ap.first) == nil)
    }

    @Test("a pause wins over a waiting request, and every status has its sentence")
    func precedenceAndSentences() async throws {
        let ap = try await PauseWindow()
        ap.waiting(ap.api)
        await ap.start()
        ap.autopilot.held[ap.api] = HeldApproval(request: "r1", rule: .ruleSet)
        #expect(ap.model.autopilotGroupStatus(ap.first) == .waitingForUser(.ruleSet))
        ap.model.pauseAutopilot(in: ap.first)
        #expect(ap.model.autopilotGroupStatus(ap.first) == .paused(.user))

        for status: AutopilotGroupStatus in [
            .paused(.user), .paused(.turnBudget), .paused(.timeBudget), .waitingForUser(.ruleSet),
        ] {
            let text = status.description
            #expect(!text.isEmpty && !text.hasPrefix("autopilot.group"), "\(status)")
        }
        #expect(AutopilotGroupStatus.paused(.user).description == Strings.text("autopilot.group.paused.user"))
        #expect(
            AutopilotGroupStatus.paused(.timeBudget).description != AutopilotGroupStatus.paused(.turnBudget).description
        )
    }
}

@Suite("Autopilot: menu and palette for pausing and stopping", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotPauseMenuTests {
    private func groupMenu(_ ap: PauseWindow, _ group: GroupID) throws -> NSMenu {
        let controller = SidebarOutlineController(model: ap.model)
        controller.start()
        let row = try #require(
            (0..<controller.outline.numberOfRows).first {
                (controller.outline.item(atRow: $0) as? SidebarNode)?.item == .group(group)
            })
        return try #require(controller.menu(forRow: row))
    }

    private func pauseItem(_ menu: NSMenu) -> NSMenuItem? {
        menu.items.first {
            [Strings.text("sidebar.group.autopilotPause"), Strings.text("sidebar.group.autopilotResume")].contains(
                $0.title)
        }
    }

    @Test("the group menu offers pause, then resume while the group is paused, next to the rule item")
    func groupMenu() async throws {
        let ap = try await PauseWindow()
        let menu = try groupMenu(ap, ap.second)
        let rule = try #require(menu.items.firstIndex { $0.title == Strings.text("autopilot.rule.menu") })
        let item = try #require(pauseItem(menu))
        #expect(item.title == Strings.text("sidebar.group.autopilotPause"))
        #expect(menu.items.firstIndex(of: item) == rule + 1)

        _ = item.target?.perform(item.action)
        #expect(ap.autopilot.pauses == [ap.second: .user])
        let resume = try #require(pauseItem(try groupMenu(ap, ap.second)))
        #expect(resume.title == Strings.text("sidebar.group.autopilotResume"))
        _ = resume.target?.perform(resume.action)
        #expect(ap.autopilot.pauses.isEmpty)
    }

    @Test("the palette offers stop only while the autopilot is on, and pause or resume for the group in front")
    func paletteItems() async throws {
        let ap = try await PauseWindow()
        ap.model.sessions.focus(ap.web)
        // The decision log's command is always there; the others depend on the state.
        let source = {
            CommandItemSource(app: ap.model).autopilotControlItems().filter { $0.id != "command:autopilot.decisions" }
        }
        #expect(source().isEmpty, "off and not paused")

        ap.model.setAutopilot(true)
        var items = source()
        #expect(items.map(\.id) == ["command:autopilot.stop", "command:autopilot.pause"])
        #expect(items[0].title == Strings.text("palette.command.autopilotStop"))
        #expect(items[1].title == Strings.format("palette.command.autopilotPause", "g2"))
        #expect(items[1].action == .command(.pauseAutopilot(ap.second)))

        let palette = PaletteModel(app: ap.model)
        palette.present(scope: .commands, query: "durdur")
        #expect(palette.sections.flatMap(\.rows).contains { $0.item.id == "command:autopilot.stop" })
        palette.present(scope: .commands)
        palette.run("command:autopilot.pause")
        #expect(ap.autopilot.pauses == [ap.second: .user])
        items = source()
        #expect(items.map(\.id) == ["command:autopilot.stop", "command:autopilot.resume"])
        #expect(items[1].title == Strings.format("palette.command.autopilotResume", "g2"))

        palette.present(scope: .commands)
        palette.run("command:autopilot.stop")
        #expect(!ap.autopilot.isOn)
        #expect(ap.autopilot.lastStop == .userStopped)
        #expect(source().map(\.id) == ["command:autopilot.resume"], "a paused group can be resumed while it is off")
    }
}

@Suite("Autopilot: the strings of pausing, stopping and the budget")
struct AutopilotPauseStringTests {
    @Test("every new key exists in Turkish and English, and the two differ")
    func catalog() {
        var keys = [
            "assistant.autopilot.notice.accountChanged", "assistant.autopilot.notice.promptsDropped",
            "assistant.autopilot.notice.groupPaused", "assistant.autopilot.notice.groupResumed",
            "assistant.autopilot.notice.budgetTurns", "assistant.autopilot.notice.budgetTime",
            "sidebar.group.autopilotPause", "sidebar.group.autopilotResume", "autopilot.group.waiting",
            "palette.command.autopilotStop", "palette.command.autopilotPause", "palette.command.autopilotResume",
            "menu.file.stopAutopilot",
        ]
        for reason in [AutopilotPauseReason.user, .turnBudget, .timeBudget] {
            keys += [
                "autopilot.group.paused.\(reason.rawValue)", "assistant.autopilot.result.paused.\(reason.rawValue)",
            ]
        }
        for key in keys {
            for language in ["tr", "en"] {
                #expect(Strings.text(key, language: language) != key, "\(key) in \(language)")
            }
            #expect(Strings.text(key, language: "tr") != Strings.text(key, language: "en"), Comment(rawValue: key))
        }
    }
}
