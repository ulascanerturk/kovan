import Foundation
import KovanCore

/// The verdict of the autopilot's rules for the request a session waits on (ADR-0036).
struct AutopilotVerdict: Sendable, Equatable {
    /// The session the verdict is for.
    let session: SessionID
    /// The request the verdict was computed for; it counts only while the session still waits on it.
    let request: String
    /// What was evaluated: the verdict counts only while the pending request still has exactly this call and tool.
    let call: ToolCall?
    /// The tool the verdict was computed for.
    let toolName: String
    /// What the rules say.
    let verdict: PolicyVerdict

    /// Whether `request` is, id and content, what the verdict was computed for.
    func matches(_ request: ApprovalRequest) -> Bool {
        request.id == self.request && request.call == call && request.toolName == toolName
    }
}

/// Everything the evaluator needs, copied on the main actor so that the evaluation can run elsewhere.
struct AutopilotPolicyInput: Sendable {
    let call: ToolCall?
    let toolName: String
    let sessionDirectory: String
    let rules: AutopilotGroupRules
    let escapesSandbox: Bool
}

/// What to ask the rules about one pending request, captured on the main actor: either an answer that needs no
/// disk (a doubt is `ask`) or the inputs of an evaluation to run elsewhere.
struct AutopilotPolicyPlan: Sendable {
    let request: String
    let call: ToolCall?
    let toolName: String
    let source: Source

    enum Source: Sendable {
        case fixed(PolicyVerdict)
        case evaluate(AutopilotPolicyInput, PolicyFileSystem)
    }
}

extension AppModel {
    /// Copies what the evaluator reads for the approval a session waits on. Nil when it waits on none.
    /// When anything needed is missing — the file system, the directory the session was launched in — the answer is
    /// `ask`: a doubt is never an approval.
    func autopilotPolicyPlan(for id: SessionID) -> AutopilotPolicyPlan? {
        guard let runtime = sessions.sessions[id], runtime.meta.agent != .none, runtime.status == .awaitingApproval,
            let request = runtime.state.pendingApproval
        else { return nil }
        let rules = workspace.group(runtime.meta.groupID)?.autopilotRules ?? .default
        func plan(_ source: AutopilotPolicyPlan.Source) -> AutopilotPolicyPlan {
            AutopilotPolicyPlan(request: request.id, call: request.call, toolName: request.toolName, source: source)
        }
        guard let fileSystem = policyFileSystem else { return plan(.fixed(.ask(.unstructured))) }
        // A session on another machine runs where its launch directory means nothing.
        if rules.ruleSet != .unrestricted, runtime.meta.remoteHostID != nil || runtime.remoteTarget != nil {
            return plan(.fixed(.ask(.outsideProject)))
        }
        guard let launch = runtime.launchDirectory else { return plan(.fixed(.ask(.outsideProject))) }
        let input = AutopilotPolicyInput(
            call: request.call, toolName: request.toolName, sessionDirectory: launch.path, rules: rules,
            escapesSandbox: runtime.meta.agent == .codex)
        return plan(.evaluate(input, fileSystem))
    }

    /// The verdict of a captured plan: evaluated off the main actor, with the deadline; a slow disk reads as `ask`.
    func autopilotVerdict(of plan: AutopilotPolicyPlan) async -> PolicyVerdict {
        switch plan.source {
        case .fixed(let verdict): return verdict
        case .evaluate(let input, let fileSystem):
            return await Self.evaluate(input, fileSystem: fileSystem, deadline: autopilotVerdictDeadline)
                ?? .ask(.unstructured)
        }
    }

    /// The verdict of the group's rules for the approval a session waits on, computed now.
    ///
    /// The inputs are read on the main actor; the evaluation, whose disk questions block, runs off it. Nil
    /// for a session that does not wait on an approval.
    func autopilotVerdict(for id: SessionID) async -> AutopilotVerdict? {
        guard let plan = autopilotPolicyPlan(for: id) else { return nil }
        let verdict = await autopilotVerdict(of: plan)
        return AutopilotVerdict(
            session: id, request: plan.request, call: plan.call, toolName: plan.toolName, verdict: verdict)
    }

    /// Evaluates off the main actor and gives up after `deadline`: nil then. A slow disk must not hold the
    /// autopilot; the evaluation may still finish later and its answer is thrown away.
    private nonisolated static func evaluate(
        _ input: AutopilotPolicyInput, fileSystem: PolicyFileSystem, deadline: Duration
    ) async -> PolicyVerdict? {
        await withCheckedContinuation { continuation in
            let race = VerdictRace(continuation)
            let timer = Task.detached {
                try? await Task.sleep(for: deadline)
                race.finish(nil)
            }
            Task.detached(priority: .userInitiated) {
                race.finish(
                    AutopilotPolicy.evaluate(
                        input.call, toolName: input.toolName, sessionDirectory: input.sessionDirectory,
                        rules: input.rules, escapesSandbox: input.escapesSandbox, fileSystem: fileSystem))
                timer.cancel()
            }
        }
    }

    /// Opens the rules screen of a group (group menu, palette).
    public func openAutopilotRules(for group: GroupID) {
        onOpenAutopilotRules?(group)
    }

    /// The rule set of a group.
    public func autopilotRuleSet(of group: GroupID) -> AutopilotRuleSet {
        workspace.group(group)?.autopilotRules.ruleSet ?? .askOnly
    }

    /// Sets a group's autopilot rule set. "Unrestricted" first asks, saying what it means; without a way to
    /// ask, or when the user cancels, nothing changes.
    /// - Returns: whether the group has the rule set afterwards.
    @discardableResult
    public func setAutopilotRuleSet(_ ruleSet: AutopilotRuleSet, for id: GroupID) async -> Bool {
        guard let group = workspace.group(id) else { return false }
        guard group.autopilotRules.ruleSet != ruleSet else { return true }
        if ruleSet == .unrestricted {
            guard let confirm = confirmUnrestrictedRules, await confirm(group.name) else { return false }
        }
        workspace.setAutopilotRuleSet(ruleSet, for: id)
        return workspace.group(id)?.autopilotRules.ruleSet == ruleSet
    }

    /// The tab groups that hold an agent session and the rule set each has, in sidebar order: what the
    /// confirmation before turning the autopilot on lists.
    public func autopilotGroupRules() -> [(name: String, ruleSet: AutopilotRuleSet)] {
        workspace.groups.compactMap { group in
            guard sessions.sessions(in: group.id).contains(where: { $0.meta.agent != .none }) else { return nil }
            return (group.name, group.autopilotRules.ruleSet)
        }
    }

    /// The text under the question before the autopilot is turned on: what the assistant may do, then the
    /// groups with the rule set each has and what that means.
    public func autopilotConfirmationMessage() -> String {
        var parts = [Strings.text("assistant.autopilot.confirm.message")]
        if keepsAutopilotDecisions { parts.append(Strings.text("assistant.autopilot.confirm.recording")) }
        let groups = autopilotGroupRules()
        if groups.isEmpty {
            parts.append(Strings.text("assistant.autopilot.confirm.noGroups"))
        } else {
            parts.append(
                Strings.text("assistant.autopilot.confirm.groups") + "\n"
                    + groups.map { "• \($0.name): \($0.ruleSet.title)" }.joined(separator: "\n"))
            if groups.contains(where: { $0.ruleSet == .askOnly }) {
                parts.append(Strings.text("assistant.autopilot.confirm.askOnly"))
            }
            if groups.contains(where: { $0.ruleSet == .unrestricted }) {
                parts.append(Strings.text("assistant.autopilot.confirm.unrestricted"))
            }
        }
        return parts.joined(separator: "\n\n")
    }
}

/// The first of two answers wins: the verdict or the deadline.
private final class VerdictRace: @unchecked Sendable {
    // Safe: the continuation is resumed once, under the lock.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<PolicyVerdict?, Never>?

    init(_ continuation: CheckedContinuation<PolicyVerdict?, Never>) { self.continuation = continuation }

    func finish(_ verdict: PolicyVerdict?) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: verdict)
    }
}
