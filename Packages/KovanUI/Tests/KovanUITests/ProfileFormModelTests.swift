import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

@Suite("Account profile form")
@MainActor
struct ProfileFormModelTests {
    private let services = FakeProfileServices()
    private let fixture = StoreFixture()
    private let secret = "sk-ant-TOP-SECRET-1234"

    private func form(existing: [AccountProfile] = []) -> ProfileFormModel {
        for profile in existing { fixture.model.accounts.save(profile) }
        return ProfileFormModel(app: fixture.model, services: services)
    }

    @Test("the badge letter follows the name until the user chooses one")
    func letterSuggestion() {
        let form = form()
        form.setName("ışık")
        #expect(form.badgeLetter == "I")
        form.setName("istanbul")
        #expect(form.badgeLetter == "İ")
        form.setBadgeLetter("x")
        #expect(form.badgeLetter == "X")
        form.setName("Work")
        #expect(form.badgeLetter == "X", "a chosen letter is kept")
    }

    @Test("an empty name and letter are reported inline and nothing happens")
    func emptyFields() {
        let form = form()
        form.submit()
        #expect(form.issues.contains(.emptyName))
        #expect(form.issues.contains(.emptyBadgeLetter))
        #expect(form.nameIssue == .emptyName)
        #expect(form.step == .details)
        #expect(services.calls.isEmpty)
    }

    @Test("a name or letter that another account already uses is reported, and clears when fixed")
    func duplicates() {
        let form = form(existing: [makeTestProfile("Work")])
        form.setName("work")
        form.submit()
        #expect(form.issues.contains(.duplicateName))
        #expect(form.issues.contains(.duplicateBadgeLetter(usedBy: "Work")))
        #expect(form.letterIssue != nil)

        form.setName("Home")
        #expect(form.issues.isEmpty, "the issues are re-checked as the user types")
        #expect(form.step == .details)
    }

    @Test("a valid form shows the hook change and writes nothing until it is approved")
    func reviewBeforeWriting() {
        let form = form()
        form.setName("Work")
        form.setAPIKey(secret)
        form.submit()

        guard case .review(let report) = form.step else {
            Issue.record("expected the review step, got \(form.step)")
            return
        }
        #expect(report.configurationFile.lastPathComponent == "settings.json")
        #expect(services.calls == [.previewHooks])
        #expect(services.secrets.isEmpty)
        #expect(fixture.model.accounts.accounts.isEmpty)

        form.backToDetails()
        #expect(form.step == .details)
        #expect(fixture.model.accounts.accounts.isEmpty)
    }

    @Test("approving creates the directory, stores the key, installs the hooks and saves the profile")
    func approve() throws {
        let form = form()
        form.setName("Work")
        form.setAPIKey(secret)
        form.submit()
        form.approveAndInstall()

        let profile = try #require(fixture.model.accounts.accounts.first)
        #expect(form.step == .saved(profile))
        #expect(
            services.calls == [
                .previewHooks,
                .createDirectory(try #require(profile.configDirectory)),
                .storeSecret(variable: "ANTHROPIC_API_KEY", account: profile.id),
                .installHooks(profile.id),
                .previewHooks,
            ])
        #expect(profile.displayName == "Work")
        #expect(profile.agent == .claudeCode)
        #expect(profile.provider == .anthropic)
        #expect(profile.secretRefs["ANTHROPIC_API_KEY"]?.account == profile.id.raw.uuidString)
        #expect(services.secrets.values.contains(secret))
        #expect(form.apiKey.isEmpty, "the key leaves the form once it is stored")
    }

    @Test("the secret value is never part of the saved profile")
    func secretNotInProfile() throws {
        let form = form()
        form.setName("Work")
        form.setAPIKey(secret)
        form.submit()
        form.approveAndInstall()

        let profile = try #require(fixture.model.accounts.accounts.first)
        let json = String(bytes: try JSONEncoder().encode(profile), encoding: .utf8) ?? ""
        #expect(!json.contains(secret))
        #expect(!"\(profile)".contains(secret))
        #expect(!"\(form.step)".contains(secret))
    }

    @Test("without a key nothing is written to the secret store")
    func noKey() throws {
        let form = form()
        form.setName("Work")
        form.submit()
        form.approveAndInstall()
        #expect(services.secrets.isEmpty)
        #expect(try #require(fixture.model.accounts.accounts.first).secretRefs.isEmpty)
    }

    @Test("a failed hook installation saves no profile and removes the key it stored")
    func installFailure() {
        services.fail("install")
        let form = form()
        form.setName("Work")
        form.setAPIKey(secret)
        form.submit()
        form.approveAndInstall()

        #expect(fixture.model.accounts.accounts.isEmpty)
        #expect(services.secrets.isEmpty)
        #expect(form.errorMessage == "fake failure")
        guard case .review = form.step else {
            Issue.record("the form stays on the review step")
            return
        }
    }

    @Test("saving without hooks does not touch the CLI configuration")
    func withoutHooks() {
        let form = form()
        form.setName("Work")
        form.submit()
        form.saveWithoutHooks()

        #expect(fixture.model.accounts.accounts.count == 1)
        #expect(!services.calls.contains { if case .installHooks = $0 { true } else { false } })
    }

    @Test("only supported agents can be chosen")
    func agents() {
        let form = form()
        form.setAgent(.codex)
        #expect(form.agent == .claudeCode)
        #expect(form.isSupported(.claudeCode))
        #expect(!form.isSupported(.codex))
        #expect(!form.isSupported(.geminiCLI))
    }

    @Test("the colour defaults to one no other account uses")
    func colour() {
        let used = makeTestProfile("Work")
        let form = form(existing: [used])
        #expect(form.colorToken != used.colorToken)
    }

    @Test("editing changes the profile in place and can replace the key")
    func edit() throws {
        let original = makeTestProfile("Work")
        fixture.model.accounts.save(original)
        let form = ProfileFormModel(app: fixture.model, services: services, editing: original)
        form.setName("Office")
        form.setColor("account.pink")
        form.setAPIKey(secret)
        form.submit()

        let saved = try #require(fixture.model.accounts.account(original.id))
        #expect(saved.displayName == "Office")
        #expect(saved.colorToken == "account.pink")
        #expect(saved.secretRefs["ANTHROPIC_API_KEY"] != nil)
        #expect(saved.configDirectory == original.configDirectory)
        #expect(fixture.model.accounts.accounts.count == 1)
        #expect(!services.calls.contains { if case .installHooks = $0 { true } else { false } })
        #expect(form.apiKey.isEmpty)
    }

    @Test("keystroke approval for the autopilot is off for a new profile, and is saved when ticked in an edit")
    func autopilotKeystroke() throws {
        let form = form()
        #expect(!form.autopilotKeystrokeApproval)
        form.setName("Work")
        form.submit()
        form.approveAndInstall()
        let created = try #require(fixture.model.accounts.accounts.first)
        #expect(!created.autopilotKeystrokeApproval)

        let edit = ProfileFormModel(app: fixture.model, services: services, editing: created)
        edit.autopilotKeystrokeApproval = true
        edit.submit()
        let stored = try #require(fixture.model.accounts.account(created.id))
        #expect(stored.autopilotKeystrokeApproval)
        #expect(ProfileFormModel(app: fixture.model, services: services, editing: stored).autopilotKeystrokeApproval)
    }

    @Test("the tools switch is on for a new profile, is saved with it and can be turned off in an edit")
    func kovanTools() throws {
        let form = form()
        #expect(form.offersKovanTools && form.offersToolsChoice)
        form.setName("Work")
        form.submit()
        form.approveAndInstall()
        let created = try #require(fixture.model.accounts.accounts.first)
        #expect(created.offersKovanTools)

        let edit = ProfileFormModel(app: fixture.model, services: services, editing: created)
        #expect(edit.offersKovanTools)
        edit.offersKovanTools = false
        edit.submit()
        let stored = try #require(fixture.model.accounts.account(created.id))
        #expect(!stored.offersKovanTools)
        #expect(stored.displayName == "Work", "nothing else changes")
        // The form opens as the profile is stored.
        #expect(!ProfileFormModel(app: fixture.model, services: services, editing: stored).offersKovanTools)
    }

    @Test("approvals stay with the CLI unless the user asks for the card; the choice reaches preview and install")
    func decideInKovan() {
        let form = form()
        form.setName("Work")
        form.submit()
        #expect(services.decisionChoices.withLock { $0 } == [false])

        // Ticking the box in the review step shows the changed hook entry again before anything is written.
        form.decidesApprovals = true
        #expect(services.decisionChoices.withLock { $0 } == [false, true])
        #expect(services.installedWithDecisions.withLock { $0.isEmpty })

        form.approveAndInstall()
        #expect(services.installedWithDecisions.withLock { $0 } == [true])
    }

    @Test("reinstalling shows the hook change first and installs only on approval; the profile is not touched")
    func reinstallHooks() {
        let existing = AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal",
            provider: .anthropic, agent: .claudeCode,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work"))
        fixture.model.accounts.save(existing)
        let form = ProfileFormModel(app: fixture.model, services: services, reinstallingHooksOf: existing)

        guard case .review = form.step else {
            Issue.record("the form starts at the hook step")
            return
        }
        #expect(form.isReinstall)
        // Two previews: one to learn how the profile is installed today, one to show.
        #expect(services.calls == [.previewHooks, .previewHooks])

        // Neither "back" nor "save without hooks" applies here.
        form.backToDetails()
        form.saveWithoutHooks()
        guard case .review = form.step else {
            Issue.record("the form stays at the hook step")
            return
        }

        form.decidesApprovals = true
        form.approveAndInstall()

        #expect(form.step == .saved(existing))
        #expect(services.installedWithDecisions.withLock { $0 } == [true])
        #expect(!services.calls.contains { if case .createDirectory = $0 { true } else { false } })
        #expect(fixture.model.accounts.accounts == [existing])
    }

    @Test("reinstalling starts from how the profile is installed: decisions in Kovan stay ticked")
    func reinstallKeepsDecisionChoice() {
        let existing = AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal",
            provider: .anthropic, agent: .claudeCode,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work"))
        // Installing with decisions would change nothing: that is how the profile is installed.
        services.unchangedWhenDeciding.withLock { $0 = true }

        let form = ProfileFormModel(app: fixture.model, services: services, reinstallingHooksOf: existing)

        #expect(form.decidesApprovals)
        guard case .review(let report) = form.step else {
            Issue.record("the form starts at the hook step")
            return
        }
        #expect(!report.isChange)
    }

    // MARK: Linking an existing account

    nonisolated private var work: ExistingClaudeAccount {
        ExistingClaudeAccount(
            shortCode: "claude-work", directory: URL(fileURLWithPath: "/tmp/kovan-tests/home/.claude-work"),
            emailAddress: "work@example.com", organizationName: "Example Inc")
    }

    nonisolated private var personal: ExistingClaudeAccount {
        ExistingClaudeAccount(
            shortCode: "claude-personal", directory: URL(fileURLWithPath: "/tmp/kovan-tests/home/.claude-personal"),
            emailAddress: "me@example.com")
    }

    @Test("with accounts already on this Mac the form starts on linking and asks for a choice")
    func linkingStartsWhenAccountsExist() {
        services.existing.withLock { $0 = [work, personal] }
        let form = form()

        #expect(form.offersLinking)
        #expect(form.isLinking)
        #expect(form.existingAccounts.map(\.shortCode) == ["claude-work", "claude-personal"])
        #expect(!form.acceptsAPIKey, "an existing account is signed in already")

        form.submit()
        #expect(form.step == .details)
        #expect(form.errorMessage == Strings.text("accounts.link.chooseFirst"))
    }

    @Test("without existing accounts the form starts on a new profile, as before")
    func newProfileWhenNothingExists() {
        let form = form()
        #expect(form.offersLinking)
        #expect(!form.isLinking)
        #expect(form.acceptsAPIKey)
    }

    @Test("linking saves a profile on the account's own directory: nothing is created, no key is stored")
    func linkExistingAccount() throws {
        services.existing.withLock { $0 = [work] }
        let form = form()

        form.selectExisting(work)
        #expect(form.name == "Work")
        #expect(form.badgeLetter == "W")
        form.submit()
        guard case .review = form.step else {
            Issue.record("the hook change is shown first")
            return
        }
        form.approveAndInstall()

        guard case .saved(let profile) = form.step else {
            Issue.record("the profile is saved")
            return
        }
        #expect(profile.configDirectory == work.directory)
        #expect(profile.planLabel == "work@example.com")
        #expect(profile.linkedShortCode == "claude-work")
        #expect(profile.secretRefs.isEmpty)
        #expect(fixture.model.accounts.accounts == [profile])
        #expect(!services.calls.contains { if case .createDirectory = $0 { true } else { false } })
        #expect(!services.calls.contains { if case .storeSecret = $0 { true } else { false } })
        #expect(services.calls.contains(.installHooks(profile.id)))
    }

    @Test("a name the user typed is not replaced by the suggestion")
    func typedNameIsKept() {
        services.existing.withLock { $0 = [work, personal] }
        let form = form()
        form.setName("Şirket")
        form.selectExisting(personal)
        #expect(form.name == "Şirket")
    }

    @Test("an account that is linked already is not offered, and its short code says so")
    func alreadyLinked() {
        services.existing.withLock { $0 = [work, personal] }
        let linked = AccountProfile(
            id: AccountID(), displayName: "Office", badgeLetter: "O", colorToken: "teal",
            provider: .anthropic, agent: .claudeCode, configDirectory: work.directory)
        let form = form(existing: [linked])

        #expect(form.existingAccounts.map(\.shortCode) == ["claude-personal"])
        form.setShortCode("claude-work")
        form.findShortCode()
        #expect(form.selectedExisting == nil)
        #expect(form.shortCodeMessage == Strings.format("accounts.link.alreadyLinked", "Office"))
    }

    @Test("a short code finds an account that is not in the list; an unknown one is reported")
    func shortCode() {
        services.resolvable.withLock { $0 = [personal] }
        let form = form()
        form.setSource(.existing)

        form.setShortCode("claude-nobody")
        form.findShortCode()
        #expect(form.shortCodeMessage == Strings.format("accounts.link.notFound", "claude-nobody"))
        #expect(form.selectedExisting == nil)

        form.setShortCode("claude-personal")
        form.findShortCode()
        #expect(form.shortCodeMessage == nil)
        #expect(form.selectedExisting == personal)
        #expect(form.existingAccounts == [personal])
        #expect(form.name == "Personal")
        #expect(form.shortCode.isEmpty)
    }

    @Test("switching to a new profile brings the API key field back and uses a directory of Kovan's")
    func backToNewProfile() {
        services.existing.withLock { $0 = [work] }
        let form = form()
        form.selectExisting(work)
        form.setSource(.new)

        #expect(form.acceptsAPIKey)
        form.setName("Fresh")
        form.submit()
        form.approveAndInstall()
        guard case .saved(let profile) = form.step else {
            Issue.record("the profile is saved")
            return
        }
        #expect(profile.configDirectory != work.directory)
        #expect(profile.linkedShortCode == nil)
        #expect(services.calls.contains { if case .createDirectory = $0 { true } else { false } })
    }
}
