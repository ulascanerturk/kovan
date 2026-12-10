import Foundation
import KovanAgents
import KovanCore
import KovanUI
import os

/// Runs the side assistant (ADR-0015): one run of the account's agent CLI per message, without a
/// terminal. The message goes in on standard input — never on the command line — and the CLI's printed
/// answer comes back; Kovan itself calls no model.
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

    func send(_ request: AssistantRequest) async -> AssistantOutcome {
        let spec: SpawnSpec
        do {
            guard let planned = try agents.assistantSpec(for: request) else {
                return .failed(KovanStrings.text("assistant.unavailable.unsupported"))
            }
            spec = planned
        } catch {
            return .failed(error.localizedDescription)
        }
        let run = HeadlessRun(spec: spec, input: Data(request.message.utf8), timeout: timeout)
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
            if let reply = agents.assistantReply(for: request.profile.agent, from: output) { return .reply(reply) }
            let message = String(bytes: errors, encoding: .utf8)?
                .split(whereSeparator: \.isNewline).last.map { String($0.prefix(300)) }
            return .failed(message ?? (status == 0 ? KovanStrings.text("assistant.error.noOutput") : "exit \(status)"))
        }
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
    private let process = OSAllocatedUnfairLock<Process?>(initialState: nil)

    init(spec: SpawnSpec, input: Data, timeout: TimeInterval) {
        self.spec = spec
        self.input = input
        self.timeout = timeout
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
        for (pipe, sink) in [(stdout, output), (stderr, errors)] {
            drained.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                sink.withLock { $0 = data }
                drained.leave()
            }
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
