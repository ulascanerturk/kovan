import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Decision log screen and settings", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotDecisionsScreenTests {
    private func row(
        _ group: GroupID, _ verdict: PolicyVerdict, by: AutopilotDecisionRecord.Decider,
        _ outcome: AutopilotDecisionRecord.Outcome, tool: String = "Bash", at seconds: TimeInterval = 0
    ) -> AutopilotDecisionRecord {
        AutopilotDecisionRecord(
            timestamp: Date(timeIntervalSince1970: 1_800_000_000 + seconds), sessionID: SessionID(raw: UUID()),
            groupID: group, agent: .claudeCode, toolName: tool, toolKind: .shell, policyVerdict: verdict,
            decidedBy: by, outcome: outcome)
    }

    private func seeded() async throws -> (DecisionFixture, AutopilotDecisionsScreenModel, GroupID) {
        let fixture = try await DecisionFixture()
        let gone = GroupID(raw: UUID())
        let first = fixture.ap.first
        fixture.log.seed([
            row(first, .allow(.readInProject), by: .assistant, .approved),
            row(first, .allow(.listedCommand), by: .assistant, .approved, at: 1),
            row(first, .ask(.unmatched), by: .policy, .leftWaiting, at: 2),
            row(fixture.ap.second, .ask(.networkTool), by: .policy, .leftWaiting, at: 3),
            row(fixture.ap.second, .ask(.unmatched), by: .user, .denied, at: 4),
            row(gone, .unrestricted(shadow: .ask(.unmatched)), by: .assistant, .approved, at: 5),
            row(gone, .unrestricted(shadow: .allow(.listedCommand)), by: .assistant, .approved, at: 6),
        ])
        return (fixture, AutopilotDecisionsScreenModel(app: fixture.model), gone)
    }

    @Test("the numbers, the group names (a deleted group has none), the rule table and the unrestricted line")
    func numbers() async throws {
        let (fixture, screen, _) = try await seeded()
        await screen.present().value

        let snapshot = try #require(screen.snapshot)
        #expect(snapshot.total == 7 && snapshot.unreadable == 0)
        #expect(snapshot.summary.approvedAutomatically == 4)
        #expect(snapshot.summary.asked == 2)
        #expect(snapshot.summary.denied == 1)
        #expect(snapshot.summary.unrestrictedApprovals == 2 && snapshot.summary.unrestrictedShadowWouldAsk == 1)
        let names = screen.groupRows.map(\.name)
        #expect(names.contains("g") && names.contains("g2") && names.contains(nil))
        #expect(names.count == 3)
        #expect(screen.ruleRows.map(\.count).reduce(0, +) == 7)
        #expect(screen.ruleRows.first { $0.rule == .unmatched }?.count == 2)
        #expect(fixture.model.workspace.group(fixture.ap.first)?.name == "g")
    }

    @Test("rows of a newer version are counted as unreadable; a log that fails shows an error; no log is unavailable")
    func states() async throws {
        let (fixture, screen, _) = try await seeded()
        fixture.log.pretendUnreadable(3)
        await screen.present().value
        #expect(screen.snapshot?.unreadable == 3)

        fixture.log.fail()
        await screen.reload().value
        #expect(screen.load == .failed)

        fixture.model.decisionLog = nil
        await screen.reload().value
        #expect(screen.load == .unavailable)
    }

    @Test("the switch writes the preference; it is kept with the window's preferences")
    func switchAndPreference() async throws {
        let (fixture, screen, _) = try await seeded()
        fixture.model.setKeepsAutopilotDecisions(false)
        #expect(!screen.keeps)
        screen.setKeeps(true)
        #expect(fixture.model.keepsAutopilotDecisions)

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-prefs-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = FileWindowPreferences(fileURL: file)
        #expect(store.load() == nil)
        store.save(WindowPreferences(inspectorWidth: 300, keepsAutopilotDecisions: true))
        #expect(store.load()?.keepsAutopilotDecisions == true)
        store.save(WindowPreferences(inspectorWidth: 300))
        #expect(store.load()?.keepsAutopilotDecisions == false, "off by default")
        try Data(#"{"inspectorWidth": 300}"#.utf8).write(to: file)
        #expect(store.load()?.keepsAutopilotDecisions == false, "a file of an older version")
    }

    @Test("deleting asks first, then empties the log")
    func deleting() async throws {
        let (fixture, screen, _) = try await seeded()
        await screen.present().value
        screen.requestDelete()
        #expect(screen.isConfirmingDelete)
        #expect(!fixture.log.allCalls.contains("deleteAll"))
        #expect(screen.handleKey(.escape))
        #expect(!screen.isConfirmingDelete, "esc drops the question first")
        #expect(!fixture.log.allCalls.contains("deleteAll"))

        screen.requestDelete()
        #expect(await screen.confirmDelete())
        #expect(fixture.log.rows.isEmpty)
        #expect(screen.snapshot?.total == 0)
    }

    @Test("an export writes what the helpers make of the rows to the chosen file, and nothing when cancelled")
    func exporting() async throws {
        let (fixture, screen, _) = try await seeded()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-export-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var asked: [(String, AutopilotDecisionsScreenModel.ExportKind)] = []
        screen.exportDestination = { name, kind in
            asked.append((name, kind))
            return directory.appendingPathComponent(name)
        }
        let records = try await fixture.log.records()

        #expect(await screen.export(.markdown))
        let markdown = try String(contentsOf: directory.appendingPathComponent(asked[0].0), encoding: .utf8)
        #expect(
            markdown == AutopilotDecisionExport.markdown(records, generatedAt: fixture.model.autopilot.now()))
        #expect(asked[0].0.hasSuffix(".md") && asked[0].0.hasPrefix("autopilot-decisions-"))

        #expect(await screen.export(.json))
        let json = try Data(contentsOf: directory.appendingPathComponent(asked[1].0))
        #expect(json == (try AutopilotDecisionExport.json(records)))
        #expect(asked[1].0.hasSuffix(".json"))

        screen.exportDestination = { _, _ in nil }
        let before = try FileManager.default.contentsOfDirectory(atPath: directory.path).count
        #expect(await screen.export(.json) == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == before)
        #expect(!screen.operationFailed)

        screen.exportDestination = { _, _ in directory.appendingPathComponent("no/such/folder/x.json") }
        #expect(await screen.export(.json) == false)
        #expect(screen.operationFailed)
    }

    @Test("esc closes the screen")
    func closing() async throws {
        let (_, screen, _) = try await seeded()
        var closed = 0
        screen.onDismiss = { closed += 1 }
        await screen.present().value
        #expect(screen.handleKey(.down) == false)
        #expect(screen.handleKey(.escape))
        #expect(closed == 1)
    }

    @Test("the palette, the model and the File menu route open the screen; the question names the log")
    func opening() async throws {
        let (fixture, _, _) = try await seeded()
        var opened = 0
        fixture.model.onOpenAutopilotDecisions = { opened += 1 }
        fixture.model.openAutopilotDecisions()
        let palette = PaletteModel(app: fixture.model)
        palette.present(scope: .commands, query: "karar")
        #expect(palette.sections.flatMap(\.rows).contains { $0.item.id == "command:autopilot.decisions" })
        palette.present(scope: .commands)
        palette.run("command:autopilot.decisions")
        #expect(opened == 2)

        fixture.model.setKeepsAutopilotDecisions(false)
        let off = fixture.model.autopilotConfirmationMessage()
        fixture.model.setKeepsAutopilotDecisions(true)
        let on = fixture.model.autopilotConfirmationMessage()
        #expect(!off.contains(Strings.text("assistant.autopilot.confirm.recording")))
        #expect(on.contains(Strings.text("assistant.autopilot.confirm.recording")))
    }

    @Test("the third choice of the question turns the autopilot and the log on together")
    func turnOnAndKeep() async throws {
        let fixture = try await DecisionFixture(keeps: false)
        // What the button does.
        fixture.model.setKeepsAutopilotDecisions(true)
        fixture.model.setAutopilot(true)
        #expect(fixture.model.autopilot.isOn && fixture.model.keepsAutopilotDecisions)
    }

    @Test("the diagnostic bundle holds the log in numbers, and nothing without a log")
    func diagnostics() async throws {
        let (fixture, _, _) = try await seeded()
        let counts = try #require(await fixture.model.diagnosticReport().autopilotDecisions)
        #expect(counts.isOn && counts.total == 7)
        #expect(counts.byDecider[.assistant] == 4 && counts.byOutcome[.denied] == 1)
        let text = await fixture.model.diagnosticText()
        #expect(text.contains("## Autopilot decisions"))
        #expect(text.contains("Rows"))
        #expect(!text.contains("ask.unmatched"), "no rule identifiers")

        fixture.model.decisionLog = nil
        #expect(await fixture.model.diagnosticReport().autopilotDecisions == nil)
    }

    @Test("every string of the screen exists in Turkish and English, and the two differ")
    func catalog() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/KovanUI/Resources/Localizable.xcstrings")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        let strings = try #require(catalog?["strings"] as? [String: Any])
        var keys = strings.keys.filter { $0.hasPrefix("autopilot.decisions.") }
        keys += [
            "assistant.autopilot.decisionsLink", "assistant.autopilot.confirm.turnOnAndKeep",
            "assistant.autopilot.confirm.recording", "palette.command.autopilotDecisions",
            "menu.file.autopilotDecisions",
        ]
        #expect(keys.count > 25)
        for key in keys {
            for language in ["tr", "en"] { #expect(Strings.text(key, language: language) != key, "\(key) \(language)") }
            #expect(Strings.text(key, language: "tr") != Strings.text(key, language: "en"), Comment(rawValue: key))
        }
    }
}
