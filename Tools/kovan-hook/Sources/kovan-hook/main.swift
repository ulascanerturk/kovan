import Darwin
import KovanIPCWire

// kovan-hook — called by agent CLIs as a hook: `kovan-hook <agent> <event>` with the payload on stdin.
//
// Contract (sdd 11.1, 11.2, Ek B): the exit code is ALWAYS 0, nothing is written to stdout except a
// decision's `stdout` text or the chained command's output, and the event is dropped when Kovan is
// not reachable. An agent must never be slowed down or broken by this binary. Diagnostics go to
// stderr only when KOVAN_HOOK_DEBUG=1.

/// Writes `bytes` to a descriptor; errors (closed pipe, ...) are ignored.
func writeAll(_ descriptor: Int32, _ bytes: [UInt8]) {
    var offset = 0
    while offset < bytes.count {
        let written = bytes[offset...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        if written > 0 {
            offset += written
        } else if written < 0 && (errno == EINTR || errno == EAGAIN) {
            continue
        } else {
            return
        }
    }
}

/// Reports `message` on stderr when debugging was asked for.
func debug(_ message: @autoclosure () -> String) {
    guard HookEnvironment.debugEnabled else { return }
    writeAll(STDERR_FILENO, Array("kovan-hook: \(message())\n".utf8))
}

/// Sends the event and, when asked, waits for a decision and prints its `stdout` text.
func deliver(_ options: HookOptions, _ environment: HookEnvironment, _ input: HookInput) {
    guard let agent = options.agent, let event = options.event else { return debug("missing agent or event") }
    let start = Clock.now()
    let wantsDecision = options.decisionTimeoutMillis > 0
    let request = WireHookRequest(
        session: environment.session,
        token: environment.token,
        agent: agent,
        event: event,
        pid: getpid(),
        ppid: getppid(),
        timestampMillis: Clock.wallMillis(),
        wantsDecision: wantsDecision,
        payload: WireEnvelope.payloadValue(stdin: input.bytes, truncated: input.truncated)
    )
    guard let descriptor = HookSocket.connect(path: environment.socket, deadline: start + 20_000_000) else {
        return debug("socket not reachable, event dropped")
    }
    defer { close(descriptor) }
    let line = WireEnvelope.hookEventLine(request)
    guard HookSocket.sendAll(descriptor, line, deadline: start + 50_000_000) else {
        return debug("send failed, event dropped")
    }
    guard wantsDecision else {
        return HookSocket.waitForPeerClose(descriptor, deadline: start + 50_000_000)
    }
    let deadline = Clock.deadline(afterMillis: options.decisionTimeoutMillis)
    if let reply = HookSocket.readLine(descriptor, deadline: deadline),
        let text = WireEnvelope.decisionStdout(fromLine: reply)
    {
        writeAll(STDOUT_FILENO, text)
    }
}

// A trap or fault inside this helper must not surface as a failing hook.
for crashSignal in [SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGBUS, SIGSEGV] {
    signal(crashSignal) { _ in _exit(0) }
}
signal(SIGPIPE, SIG_IGN)

let options = HookOptions.parse(CommandLine.arguments)
let input = HookInput.read()
if let environment = HookEnvironment.read() {
    deliver(options, environment, input)
} else {
    debug("not in a Kovan session")
}
if let chain = options.chain { ChainRunner.run(chain, stdin: input.bytes) }
exit(0)
