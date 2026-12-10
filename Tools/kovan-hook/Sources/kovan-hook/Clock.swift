import Darwin

/// Monotonic and wall-clock time in the units the hook budgets in.
enum Clock {
    /// Nanoseconds on the monotonic clock.
    static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC) }

    /// Unix time in milliseconds.
    static func wallMillis() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_REALTIME) / 1_000_000) }

    /// `milliseconds` after now, as an absolute monotonic time.
    static func deadline(afterMillis milliseconds: Int) -> UInt64 {
        now() + UInt64(max(0, milliseconds)) * 1_000_000
    }

    /// Whole milliseconds until `deadline`, rounded up, at least 0.
    static func remainingMillis(until deadline: UInt64) -> Int32 {
        let current = now()
        guard deadline > current else { return 0 }
        return Int32(clamping: (deadline - current + 999_999) / 1_000_000)
    }
}
