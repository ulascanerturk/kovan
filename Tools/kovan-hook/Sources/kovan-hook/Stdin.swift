import Darwin
import KovanIPCWire

/// Standard input as the CLI delivered it.
struct HookInput {
    /// At most `Wire.maxPayloadBytes` bytes.
    var bytes: [UInt8] = []
    /// Whether more input followed (it was read and discarded).
    var truncated = false

    /// Longest time to wait for the CLI to close stdin.
    static let readBudgetMillis = 5_000

    /// Reads stdin to the end, keeping the first 1 MiB. A terminal on stdin counts as empty.
    static func read() -> HookInput {
        var input = HookInput()
        guard isatty(STDIN_FILENO) == 0 else { return input }
        let deadline = Clock.deadline(afterMillis: readBudgetMillis)
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let remaining = Clock.remainingMillis(until: deadline)
            if remaining == 0 { break }
            var descriptor = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, min(remaining, 1_000))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }
            let count = chunk.withUnsafeMutableBytes { Darwin.read(STDIN_FILENO, $0.baseAddress, $0.count) }
            if count > 0 {
                input.append(chunk[0..<count])
            } else if count == 0 || (errno != EINTR && errno != EAGAIN) {
                break
            }
        }
        return input
    }

    private mutating func append(_ slice: ArraySlice<UInt8>) {
        let room = Wire.maxPayloadBytes - bytes.count
        if slice.count > room { truncated = true }
        if room > 0 { bytes.append(contentsOf: slice.prefix(room)) }
    }
}
