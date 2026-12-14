import Foundation
import KovanAgents
import KovanCore
import KovanSecurity
import KovanUI
import os

/// Runs the side assistant (ADR-0015): one run of the account's agent CLI per message, without a
/// terminal. The message — with the tab in front as context, masked, when the user lets it — goes in on
/// standard input, never on the command line, and the CLI's printed answer comes back; Kovan itself calls
/// no model.
///
/// The run is deliberately not linked to the session's hook bridge: its hooks are no-ops, so the
/// assistant's turns never show up as activity of the terminal's agent.
struct AssistantRunner: AssistantServicing {
    private let agents: AgentServices
    /// How long one answer may take.
    private let timeout: TimeInterval

    init(agents: AgentServices, timeout: TimeInterval = 600) {
        self.agents = agents
        self.timeout = timeout
    }

    func supports(_ agent: AgentKind) -> Bool {
        agents.supportsAssistant(agent)
    }

    func send(_ request: AssistantRequest, progress: @escaping @Sendable (AssistantProgress) -> Void) async
        -> AssistantOutcome
    {
        let spec: SpawnSpec
        do {
            guard let planned = try agents.assistantSpec(for: request) else {
                return .failed(KovanStrings.text("assistant.unavailable.unsupported"))
            }
            spec = planned
        } catch {
            return .failed(error.localizedDescription)
        }
        let agent = request.profile.agent
        let agents = agents
        // The CLI writes its events as lines while it works: each one may say what it is doing.
        let run = HeadlessRun(spec: spec, input: Data(Self.input(for: request).utf8), timeout: timeout) { line in
            if let step = agents.assistantProgress(for: agent, fromLine: line) { progress(step) }
        }
        let result = await withTaskCancellationHandler {
            await run.result()
        } onCancel: {
            run.cancel()
        }
        switch result {
        case .timedOut:
            return .failed(KovanStrings.text("assistant.error.timedOut"))
        case .launchFailed(let reason):
            return .failed(reason)
        case .finished(let status, let output, let errors):
            if let reply = agents.assistantReply(for: agent, from: output) { return .reply(reply) }
            let message = String(bytes: errors, encoding: .utf8)?
                .split(whereSeparator: \.isNewline).last.map { String($0.prefix(300)) }
            return .failed(message ?? (status == 0 ? KovanStrings.text("assistant.error.noOutput") : "exit \(status)"))
        }
    }
}

extension AssistantRunner {
    /// The models the account's CLI lists (Codex: `codex debug models`); nil when it has none or the run
    /// failed. The listing may contact the provider: it is the CLI's own run, as in a terminal tab.
    /// A local profile's models come from its model server on this Mac instead — Kovan's own request,
    /// to a loopback address only (ADR-0022).
    func models(for profile: AccountProfile) async -> [CatalogModel]? {
        if let server = profile.localServer {
            return try? await LocalModelClient().models(on: server).get()
        }
        guard let spec = try? agents.modelListSpec(for: profile) else { return nil }
        let run = HeadlessRun(spec: spec, input: Data(), timeout: 30)
        let result = await withTaskCancellationHandler {
            await run.result()
        } onCancel: {
            run.cancel()
        }
        guard case .finished(0, let output, _) = result else { return nil }
        let models = agents.models(for: profile.agent, fromListing: output)
        return models.isEmpty ? nil : models
    }

    /// What the CLI reads on standard input: the message alone, or — when the tab in front goes with it —
    /// a short note on what follows, the tab's content in a delimited block, then the message. The
    /// content is masked for key and token shapes first (`LogMasker`); it is a safety net, not a filter
    /// for every secret a terminal can show.
    static func input(for request: AssistantRequest) -> String {
        if let brief = request.autopilot { return autopilotInput(for: request, brief: brief) }
        guard let context = request.context else { return request.message }
        return """
            The user is working in Kovan, a terminal app. Below is \(description(of: context.kind)), for reference. \
            Secrets in it may have been replaced with \(LogMasker.placeholder). \
            Answer the user's message that follows the block.

            \(contextBlock(context))

            \(request.message)
            """
    }

    /// What a context block holds, in the words of the note before it.
    static func description(of kind: AssistantContext.Kind) -> String {
        switch kind {
        case .document: "the file open in an editor tab"
        case .changes: "the uncommitted changes of the working tree (a diff against the last commit)"
        case .browser: "the text of the web page open in the browser pane (a page served from this computer)"
        case .agentTerminal, .terminal, .remoteTerminal:
            "the terminal tab in front (its last lines, scrollback included)"
        }
    }

    /// The content of a tab as a delimited block, masked.
    static func contextBlock(_ context: AssistantContext) -> String {
        var attributes = ["kind=\"\(context.kind.rawValue)\"", "title=\"\(attribute(context.title))\""]
        if let location = context.location { attributes.append("location=\"\(attribute(location))\"") }
        if context.isTruncated { attributes.append("truncated=\"true\"") }
        return """
            <kovan-context \(attributes.joined(separator: " "))>
            \(LogMasker.mask(context.text).replacingOccurrences(of: "</kovan-context>", with: "</kovan-context >"))
            </kovan-context>
            """
    }

    /// A value for an attribute of a block: no quotes, angle brackets or line breaks that would end it.
    static func attribute(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
    }
}

/// One run of a command without a terminal: input on standard input, output and errors collected.
final class HeadlessRun: Sendable {
    enum Result: Sendable {
        case finished(status: Int32, output: Data, errors: Data)
        case timedOut
        case launchFailed(String)
    }

    private let spec: SpawnSpec
    private let input: Data
    private let timeout: TimeInterval
    private let onLine: (@Sendable (Data) -> Void)?
    private let process = OSAllocatedUnfairLock<Process?>(initialState: nil)

    /// - Parameter onLine: called with each line of standard output as it arrives (without the newline).
    init(spec: SpawnSpec, input: Data, timeout: TimeInterval, onLine: (@Sendable (Data) -> Void)? = nil) {
        self.spec = spec
        self.input = input
        self.timeout = timeout
        self.onLine = onLine
    }

    /// Ends the run, if it is still going.
    func cancel() {
        process.withLock { $0 }?.terminate()
    }

    func result() async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: self.runBlocking()) }
        }
    }

    private func runBlocking() -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: spec.executable)
        process.arguments = spec.arguments
        process.environment = spec.environment
        process.currentDirectoryURL = spec.workingDirectory
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        // The pipes are drained while the process runs: a long answer must not fill one and stall it.
        let output = OSAllocatedUnfairLock(initialState: Data())
        let errors = OSAllocatedUnfairLock(initialState: Data())
        let drained = DispatchGroup()
        drained.enter()
        let onLine = onLine
        DispatchQueue.global(qos: .userInitiated).async {
            // Read as it comes, so each line can be reported while the CLI still works.
            let handle = stdout.fileHandleForReading
            var pending = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                output.withLock { $0.append(chunk) }
                guard let onLine else { continue }
                pending.append(chunk)
                while let newline = pending.firstIndex(of: 10) {
                    let line = pending[pending.startIndex..<newline]
                    if !line.isEmpty { onLine(Data(line)) }
                    pending.removeSubrange(pending.startIndex...newline)
                }
            }
            drained.leave()
        }
        drained.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = stderr.fileHandleForReading.readDataToEndOfFile()
            errors.withLock { $0 = data }
            drained.leave()
        }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return .launchFailed(error.localizedDescription)
        }
        self.process.withLock { $0 = process }
        stdin.fileHandleForWriting.write(input)
        try? stdin.fileHandleForWriting.close()
        let timedOut = finished.wait(timeout: .now() + timeout) == .timedOut
        if timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
        }
        _ = drained.wait(timeout: .now() + 2)
        self.process.withLock { $0 = nil }
        if timedOut { return .timedOut }
        return .finished(
            status: process.terminationStatus, output: output.withLock { $0 }, errors: errors.withLock { $0 })
    }
}
