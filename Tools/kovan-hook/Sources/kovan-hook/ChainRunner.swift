import Darwin

/// Runs the `--chain` command (`/bin/sh -c`) with the same stdin bytes the hook received.
///
/// The command inherits stdout and stderr, so its output reaches the CLI unchanged. Its exit status
/// is deliberately not propagated: the hook always exits 0 (sdd Ek B), a failing chained command
/// must not look like a failing Kovan hook to the agent.
enum ChainRunner {
    static func run(_ command: String, stdin input: [UInt8]) {
        var pipeEnds: [Int32] = [0, 0]
        guard pipe(&pipeEnds) == 0 else { return }
        guard let pid = spawn(command, stdinDescriptor: pipeEnds[0], closing: pipeEnds[1]) else {
            close(pipeEnds[0])
            close(pipeEnds[1])
            return
        }
        close(pipeEnds[0])
        let reaped = feed(pipeEnds[1], input, child: pid)
        close(pipeEnds[1])
        if !reaped {
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        }
    }

    private static func spawn(_ command: String, stdinDescriptor: Int32, closing writeEnd: Int32) -> pid_t? {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, stdinDescriptor, STDIN_FILENO)
        posix_spawn_file_actions_addclose(&actions, stdinDescriptor)
        posix_spawn_file_actions_addclose(&actions, writeEnd)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The hook ignores SIGPIPE; the chained command gets the default disposition back.
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))
        let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("sh"), strdup("-c"), strdup(command), nil]
        defer { for pointer in arguments { free(pointer) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, "/bin/sh", &actions, &attributes, arguments, environ)
        return status == 0 ? pid : nil
    }

    /// Writes `input` to the child without ever blocking on a child that does not read.
    /// Returns `true` when the child exited (and was reaped) while feeding.
    private static func feed(_ descriptor: Int32, _ input: [UInt8], child: pid_t) -> Bool {
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var offset = 0
        while offset < input.count {
            let written = input[offset...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else if written < 0 && errno == EAGAIN {
                var entry = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                _ = poll(&entry, 1, 50)
                var status: Int32 = 0
                if waitpid(child, &status, WNOHANG) == child { return true }
            } else {
                break  // EPIPE: the command stopped reading
            }
        }
        return false
    }
}
