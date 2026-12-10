import Darwin
import Foundation

/// Monotonic clock in nanoseconds.
func nowNanos() -> UInt64 {
    clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
}

func millis(_ nanos: UInt64) -> Double {
    Double(nanos) / 1_000_000
}

/// User + system CPU time of this process, in seconds.
func processCPUSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
    let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
    return user + system
}

/// Physical footprint of this process in bytes (what Activity Monitor shows as "Memory").
func physicalFootprintBytes() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}

struct Distribution {
    let count: Int
    let p50: Double
    let p95: Double
    let p99: Double
    let max: Double
    let mean: Double

    init(_ samples: [Double]) {
        let sorted = samples.sorted()
        count = sorted.count
        func percentile(_ fraction: Double) -> Double {
            guard !sorted.isEmpty else { return .nan }
            let rank = Int((Double(sorted.count) * fraction).rounded(.up)) - 1
            return sorted[Swift.min(Swift.max(rank, 0), sorted.count - 1)]
        }
        p50 = percentile(0.50)
        p95 = percentile(0.95)
        p99 = percentile(0.99)
        max = sorted.last ?? .nan
        mean = sorted.isEmpty ? .nan : sorted.reduce(0, +) / Double(sorted.count)
    }

    var fields: [String: Double] {
        ["n": Double(count), "p50_ms": p50, "p95_ms": p95, "p99_ms": p99, "max_ms": max, "mean_ms": mean]
    }
}

/// Prints one machine-readable result line: `RESULT {json}`.
func emitResult(_ name: String, _ fields: [String: Any]) {
    var payload = fields
    payload["bench"] = name
    let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
    print("RESULT " + (String(data: data, encoding: .utf8) ?? "{}"))
    fflush(stdout)
}

/// Deterministic test content. `kind`: `ascii` (80-column printable lines),
/// `ansi` (a colour change every few cells), `utf8` (Turkish text, box drawing, emoji).
func generateWorkload(kind: String, megabytes: Int, to path: String) throws {
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
    let words = ["değişiklik", "ölçüm", "İstanbul", "ığdır", "çalışıyor", "şema", "güncelle", "─┼─", "✓", "🐝"]
    var block = [UInt8]()
    block.reserveCapacity(1 << 20)
    while block.count < 1 << 20 {
        switch kind {
        case "ansi":
            for _ in 0..<10 {
                block.append(contentsOf: "\u{1b}[38;5;\(next() % 256)m".utf8)
                for _ in 0..<8 { block.append(UInt8(33 + next() % 94)) }
            }
            block.append(contentsOf: "\u{1b}[0m\n".utf8)
        case "utf8":
            var columns = 0
            while columns < 70 {
                let word = words[Int(next() % UInt64(words.count))]
                block.append(contentsOf: word.utf8)
                block.append(32)
                columns += word.count + 1
            }
            block.append(10)
        default:
            for _ in 0..<79 { block.append(UInt8(32 + next() % 95)) }
            block.append(10)
        }
    }
    FileManager.default.createFile(atPath: path, contents: nil)
    let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
    let data = Data(block)
    for _ in 0..<megabytes { try handle.write(contentsOf: data) }
    try handle.close()
}
