import Darwin
import Foundation

/// Runs a short-lived helper process with its input given at once and its output, time and size bounded.
///
/// Spawned with `posix_spawn` and reaped with `waitpid` on the run's own thread, not through Foundation's
/// `Process`: under many concurrent spawns `Process.waitUntilExit()` was seen to wait for ever for a child
/// that had exited (2026-12-12). The child gets its three pipes and nothing else
/// (`POSIX_SPAWN_CLOEXEC_DEFAULT`); the parent's ends are close-on-exec, so a terminal forked meanwhile
/// does not keep them open.
enum BoundedProcess {
    /// What a run produced.
    struct Outcome: Sendable {
        /// The exit status, or the number of the signal that ended the process.
        var status: Int32
        var standardOutput: Data
        var standardError: Data
        /// The process was stopped because it took too long.
        var timedOut: Bool
        /// The process was stopped because its output reached the limit.
        var truncated: Bool
    }

    /// Why a process could not be started.
    struct SpawnError: LocalizedError {
        let code: Int32
        var errorDescription: String? { String(cString: strerror(code)) }
    }

    /// Most bytes kept from standard error.
    static let errorLimit = 64 * 1024
    /// How long a stopped process is given between `SIGTERM` and `SIGKILL`.
    static let killGrace: TimeInterval = 0.2
    /// How long the pipes are read after the process was stopped: a process it started may hold them.
    static let drainGrace: TimeInterval = 1.0

    /// - Parameters:
    ///   - environment: the whole environment of the process; nil inherits Kovan's.
    ///   - workingDirectory: where the process runs; nil inherits Kovan's.
    static func run(
        executable: URL, arguments: [String], input: Data, timeout: Duration, outputLimit: Int,
        environment: [String: String]? = nil, workingDirectory: URL? = nil
    ) async throws -> Outcome {
        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        let request = Request(
            executable: executable.path, arguments: [executable.path] + arguments, input: input, timeout: seconds,
            outputLimit: outputLimit, environment: environment, workingDirectory: workingDirectory?.path)
        return try await withCheckedThrowingContinuation { continuation in
            // A thread of its own: the run blocks in `poll` and `waitpid`, which must not hold a thread of
            // the cooperative pool or of a dispatch queue.
            let thread = Thread {
                continuation.resume(with: Result { try request.run() })
            }
            thread.qualityOfService = .utility
            thread.start()
        }
    }

    /// One run, everything it needs as plain values.
    private struct Request: Sendable {
        var executable: String
        var arguments: [String]
        var input: Data
        var timeout: TimeInterval
        var outputLimit: Int
        var environment: [String: String]?
        var workingDirectory: String?

        func run() throws -> Outcome {
            let pipes = try Pipes()
            defer { pipes.closeAll() }
            let pid = try spawn(pipes)
            pipes.closeChildEnds()
            var io = Streams(pipes: pipes, input: input, outputLimit: outputLimit)
            let deadline = Date().addingTimeInterval(timeout)
            var stop = Stop()
            while !io.isDone {
                if stop.at == nil, Date() >= deadline {
                    stop.begin(pid)
                    io.timedOut = true
                }
                if io.truncated, stop.at == nil { stop.begin(pid) }
                stop.escalate(pid)
                if stop.drainedTooLong { break }
                io.pump(timeoutMilliseconds: 50)
            }
            let status = reap(pid, deadline: deadline, stop: &stop, io: &io)
            return Outcome(
                status: status, standardOutput: io.output, standardError: io.error, timedOut: io.timedOut,
                truncated: io.truncated)
        }

        /// Starts the process with the pipes as its standard input, output and error.
        private func spawn(_ pipes: Pipes) throws -> pid_t {
            var actions = posix_spawn_file_actions_t(nil as OpaquePointer?)
            posix_spawn_file_actions_init(&actions)
            defer { posix_spawn_file_actions_destroy(&actions) }
            posix_spawn_file_actions_adddup2(&actions, pipes.inputRead, 0)
            posix_spawn_file_actions_adddup2(&actions, pipes.outputWrite, 1)
            posix_spawn_file_actions_adddup2(&actions, pipes.errorWrite, 2)
            if let workingDirectory { posix_spawn_file_actions_addchdir_np(&actions, workingDirectory) }

            var attributes = posix_spawnattr_t(nil as OpaquePointer?)
            posix_spawnattr_init(&attributes)
            defer { posix_spawnattr_destroy(&attributes) }
            var defaults = sigset_t()
            sigfillset(&defaults)
            var empty = sigset_t()
            sigemptyset(&empty)
            posix_spawnattr_setsigdefault(&attributes, &defaults)
            posix_spawnattr_setsigmask(&attributes, &empty)
            posix_spawnattr_setflags(
                &attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

            let argv = CStrings(arguments)
            defer { argv.free() }
            var pid: pid_t = 0
            let code: Int32
            if let environment {
                let envp = CStrings(environment.map { "\($0.key)=\($0.value)" })
                defer { envp.free() }
                code = posix_spawn(&pid, executable, &actions, &attributes, argv.pointers, envp.pointers)
            } else {
                code = posix_spawn(&pid, executable, &actions, &attributes, argv.pointers, environ)
            }
            guard code == 0 else { throw SpawnError(code: code) }
            return pid
        }

        /// Waits for the process to end, stopping it when the deadline passes; its exit status, or the
        /// number of the signal that ended it.
        private func reap(_ pid: pid_t, deadline: Date, stop: inout Stop, io: inout Streams) -> Int32 {
            var status: Int32 = 0
            while true {
                let result = waitpid(pid, &status, WNOHANG)
                if result == pid { break }
                if result == -1, errno != EINTR { return -1 }
                if stop.at == nil, Date() >= deadline {
                    stop.begin(pid)
                    io.timedOut = true
                }
                stop.escalate(pid)
                usleep(2000)
            }
            let signal = status & 0x7f
            return signal == 0 ? (status >> 8) & 0xff : signal
        }
    }

    /// Stopping a process: `SIGTERM` first, `SIGKILL` after a moment.
    private struct Stop {
        var at: Date?
        var killed = false

        mutating func begin(_ pid: pid_t) {
            at = Date()
            kill(pid, SIGTERM)
        }

        mutating func escalate(_ pid: pid_t) {
            guard let at, !killed, Date().timeIntervalSince(at) >= BoundedProcess.killGrace else { return }
            killed = true
            kill(pid, SIGKILL)
        }

        /// Whether reading has gone on long enough after the stop.
        var drainedTooLong: Bool {
            at.map { Date().timeIntervalSince($0) >= BoundedProcess.drainGrace } ?? false
        }
    }

    /// The three pipes of a run. Every descriptor is close-on-exec, the parent's ends are non-blocking,
    /// and writing into a closed input pipe returns an error instead of raising `SIGPIPE`.
    private final class Pipes: @unchecked Sendable {
        // @unchecked: used only by the thread of its run.
        let inputRead: Int32, inputWrite: Int32
        let outputRead: Int32, outputWrite: Int32
        let errorRead: Int32, errorWrite: Int32
        private var open: Set<Int32>

        init() throws {
            func make() throws -> (Int32, Int32) {
                var fds: [Int32] = [-1, -1]
                guard pipe(&fds) == 0 else { throw SpawnError(code: errno) }
                for fd in fds { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
                return (fds[0], fds[1])
            }
            (inputRead, inputWrite) = try make()
            (outputRead, outputWrite) = try make()
            (errorRead, errorWrite) = try make()
            open = [inputRead, inputWrite, outputRead, outputWrite, errorRead, errorWrite]
            for fd in [inputWrite, outputRead, errorRead] {
                _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            }
            _ = fcntl(inputWrite, F_SETNOSIGPIPE, 1)
        }

        func closeChildEnds() {
            for fd in [inputRead, outputWrite, errorWrite] { close(fd) }
        }

        func close(_ fd: Int32) {
            guard open.remove(fd) != nil else { return }
            Darwin.close(fd)
        }

        func closeAll() {
            for fd in open { Darwin.close(fd) }
            open = []
        }
    }

    /// The reading and writing of a run.
    private struct Streams {
        let pipes: Pipes
        let input: Data
        let outputLimit: Int
        var written = 0
        var output = Data()
        var error = Data()
        var outputOpen = true
        var errorOpen = true
        var inputOpen = true
        var truncated = false
        var timedOut = false

        init(pipes: Pipes, input: Data, outputLimit: Int) {
            self.pipes = pipes
            self.input = input
            self.outputLimit = outputLimit
            if input.isEmpty { closeInput() }
        }

        /// Both outputs reached their end.
        var isDone: Bool { !outputOpen && !errorOpen }

        /// Waits up to the timeout for a pipe to be ready, then moves what it can.
        mutating func pump(timeoutMilliseconds: Int32) {
            var fds: [pollfd] = []
            if outputOpen { fds.append(pollfd(fd: pipes.outputRead, events: Int16(POLLIN), revents: 0)) }
            if errorOpen { fds.append(pollfd(fd: pipes.errorRead, events: Int16(POLLIN), revents: 0)) }
            if inputOpen { fds.append(pollfd(fd: pipes.inputWrite, events: Int16(POLLOUT), revents: 0)) }
            guard !fds.isEmpty, poll(&fds, nfds_t(fds.count), timeoutMilliseconds) > 0 else { return }
            for entry in fds where entry.revents != 0 {
                if entry.fd == pipes.outputRead { readOutput() }
                if entry.fd == pipes.errorRead { readError() }
                if entry.fd == pipes.inputWrite { writeInput() }
            }
        }

        private mutating func readOutput() {
            let (chunk, ended) = Self.read(pipes.outputRead)
            output.append(chunk)
            if output.count >= outputLimit {
                output = output.prefix(outputLimit)
                truncated = true
                closeOutput()
            } else if ended {
                closeOutput()
            }
        }

        private mutating func readError() {
            let (chunk, ended) = Self.read(pipes.errorRead)
            // Past the limit the rest is read and dropped, so that the process is not held up.
            if error.count < BoundedProcess.errorLimit {
                error.append(chunk.prefix(BoundedProcess.errorLimit - error.count))
            }
            if ended {
                errorOpen = false
                pipes.close(pipes.errorRead)
            }
        }

        private mutating func writeInput() {
            while written < input.count {
                let count = input.withUnsafeBytes { buffer in
                    Darwin.write(pipes.inputWrite, buffer.baseAddress! + written, input.count - written)
                }
                if count > 0 {
                    written += count
                } else if count == -1, errno == EINTR {
                    continue
                } else {
                    // Full for now (EAGAIN), or the process stopped reading (EPIPE): nothing more to do now.
                    if errno != EAGAIN { closeInput() }
                    return
                }
            }
            closeInput()
        }

        private mutating func closeOutput() {
            outputOpen = false
            pipes.close(pipes.outputRead)
        }

        private mutating func closeInput() {
            inputOpen = false
            pipes.close(pipes.inputWrite)
        }

        /// What can be read now; whether the end was reached (or the pipe failed).
        private static func read(_ fd: Int32) -> (Data, Bool) {
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 64 * 1024)
            while true {
                let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
                if count > 0 {
                    data.append(contentsOf: buffer.prefix(count))
                } else if count == 0 {
                    return (data, true)
                } else if errno == EINTR {
                    continue
                } else {
                    return (data, errno != EAGAIN)
                }
            }
        }
    }

    /// C strings for `posix_spawn`, freed by the caller.
    private struct CStrings {
        let pointers: [UnsafeMutablePointer<CChar>?]

        init(_ strings: [String]) {
            pointers = strings.map { strdup($0) } + [nil]
        }

        func free() {
            for pointer in pointers { Darwin.free(pointer) }
        }
    }
}
