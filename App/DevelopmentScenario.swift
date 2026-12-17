import AppKit
import KovanCore
import KovanUI

/// Sessions an unbundled development build opens by itself at launch, for automated end-to-end checks
/// and measurements. Never used by the bundled app: the agent scenario installs hooks into the
/// profiles it creates without showing the change first.
///
/// - `KOVAN_AUTOSTART_AGENT=<name>[,<name>…]`: creates the missing profiles and opens agent tabs.
/// - `KOVAN_AUTOSTART_KIND=<claude-code|codex>`: the agent of the profiles it creates (default Claude Code).
/// - `KOVAN_AUTOSTART_GRID=<groups>x<tabs>`: how many groups and agent tabs per group (default `1x1`);
///   the profiles are used in turn.
/// - `KOVAN_AUTOSTART_SHELLS=<count>`: opens that many plain shell tabs in the first group.
/// - `KOVAN_AUTOSTART_LINK=<short code>[,<short code>…]`: links existing Claude accounts of the home
///   the build was given (see `DataLocation.accountsHome`) and opens an agent tab with each.
/// - `KOVAN_AUTOSTART_REMOTE=<machine>[:<port>][,…]`: saves a remote machine profile that reconnects for
///   each and opens a tab that connects to it (ADR-0035) — `127.0.0.1:1` shows a refused connection.
struct DevelopmentScenario {
    var profileNames: [String] = []
    var agent = AgentKind.claudeCode
    var groups = 1
    var tabsPerGroup = 1
    var shells = 0
    var linkedShortCodes: [String] = []
    /// The remote machines to connect to: machine and optional port.
    var remotes: [(host: String, port: Int?)] = []
    /// `KOVAN_ASSISTANT_PROMPT=<message>[|<message>…]`: sent, one after the other, to the side
    /// assistant once the other sessions are open; the assistant runs with the active session's account
    /// when none is chosen yet.
    var assistantPrompts: [String] = []
    /// `KOVAN_ASSISTANT_CONTEXT=0|1`: whether those messages carry the tab in front (default: the
    /// assistant's own setting).
    var assistantContext: Bool?

    /// The scenario the environment asks for, or nil.
    static func current(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> DevelopmentScenario? {
        var scenario = DevelopmentScenario()
        scenario.profileNames = (environment["KOVAN_AUTOSTART_AGENT"] ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if let kind = environment["KOVAN_AUTOSTART_KIND"].flatMap(AgentKind.init(rawValue:)), kind != .none {
            scenario.agent = kind
        }
        let grid = (environment["KOVAN_AUTOSTART_GRID"] ?? "").lowercased().split(separator: "x").compactMap { Int($0) }
        if grid.count == 2, grid.allSatisfy({ (1...20).contains($0) }) {
            (scenario.groups, scenario.tabsPerGroup) = (grid[0], grid[1])
        }
        scenario.shells = min(max(Int(environment["KOVAN_AUTOSTART_SHELLS"] ?? "") ?? 0, 0), 100)
        scenario.linkedShortCodes = (environment["KOVAN_AUTOSTART_LINK"] ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        scenario.assistantPrompts = (environment["KOVAN_ASSISTANT_PROMPT"] ?? "")
            .split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        scenario.assistantContext = environment["KOVAN_ASSISTANT_CONTEXT"].flatMap { ["0": false, "1": true][$0] }
        scenario.remotes = (environment["KOVAN_AUTOSTART_REMOTE"] ?? "").split(separator: ",").compactMap { entry in
            // `machine` or `machine:port`; an entry without a machine is skipped.
            let parts = entry.trimmingCharacters(in: .whitespaces)
                .split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard let host = parts.first, !host.isEmpty else { return nil }
            return (String(host), parts.count == 2 ? Int(parts[1]) : nil)
        }
        let isEmpty =
            scenario.profileNames.isEmpty && scenario.shells == 0 && scenario.linkedShortCodes.isEmpty
            && scenario.remotes.isEmpty
        return isEmpty ? nil : scenario
    }

    /// Opens the sessions. Errors are shown like any other launch error.
    @MainActor
    func run(in model: AppModel, agents: AgentServices?) async {
        guard let first = model.workspace.groups.first else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        do {
            for _ in 0..<shells {
                try await model.sessions.openShell(in: first.id, cwd: home)
            }
            for remote in remotes {
                let profile = RemoteHost(
                    displayName: remote.host, host: remote.host, port: remote.port, reconnects: true)
                let saved = model.remoteHosts.hosts.first { $0.displayName == profile.displayName }
                if saved == nil { model.remoteHosts.save(profile) }
                try await model.sessions.openRemote(saved ?? profile, in: first.id)
            }
            guard let agents else { return }
            for (index, shortCode) in linkedShortCodes.enumerated() {
                let profile = try agents.linkProfile(
                    shortCode: shortCode, colorToken: KovanColor.accountTokens[index % KovanColor.accountTokens.count])
                model.accounts.save(profile)
                try await model.sessions.openAgent(profile: profile, model: nil, in: first.id, cwd: home)
            }
            defer { askAssistant(in: model) }
            guard !profileNames.isEmpty else { return }
            let profiles = try profileNames.enumerated().map { index, name in
                try profile(named: name, colorIndex: index, in: model, agents: agents)
            }
            for group in 0..<groups {
                let target = group == 0 ? first.id : model.newGroup(named: "grup-\(group + 1)")
                for tab in 0..<tabsPerGroup {
                    let profile = profiles[(group * tabsPerGroup + tab) % profiles.count]
                    try await model.sessions.openAgent(profile: profile, model: nil, in: target, cwd: home)
                }
            }
        } catch {
            model.lastError = error.localizedDescription
            NSLog("Kovan: the launch scenario failed. %@", error.localizedDescription)
        }
    }

    /// Sends the scenario's messages to the assistant, each after the answer to the one before.
    @MainActor
    private func askAssistant(in model: AppModel) {
        guard !assistantPrompts.isEmpty else { return }
        if model.assistantProfile == nil, let account = model.sessions.activeSession?.meta.accountID {
            model.selectAssistantAccount(account)
        }
        if let assistantContext { model.assistantIncludesContext = assistantContext }
        let prompts = assistantPrompts
        let readsTerminal = model.assistantIncludesContext
        Task {
            // With context on, the terminal in front gets a moment to print what the message should carry.
            if readsTerminal { try? await Task.sleep(for: .seconds(1)) }
            for prompt in prompts {
                model.assistant.draft = prompt
                await model.sendToAssistant()?.value
            }
        }
    }

    @MainActor
    private func profile(
        named name: String, colorIndex: Int, in model: AppModel, agents: AgentServices
    ) throws -> AccountProfile {
        if let existing = model.accounts.accounts.first(where: { $0.displayName == name }) { return existing }
        let tokens = KovanColor.accountTokens
        let created = try agents.makeProfile(
            name: name, badgeLetter: AccountProfile.suggestedBadgeLetter(for: name),
            colorToken: tokens[colorIndex % tokens.count], agent: agent)
        model.accounts.save(created)
        return created
    }
}
