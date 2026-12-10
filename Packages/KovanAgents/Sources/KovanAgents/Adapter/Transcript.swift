import Foundation
import KovanCore

/// Shared pieces of reading a CLI's session transcript (sdd 14.4).
enum Transcript {
    /// The `transcript_path` of a hook payload: an absolute path to a `.jsonl` file, or nil.
    static func path(in raw: RawHookEvent) -> URL? {
        guard let payload = (try? JSONSerialization.jsonObject(with: raw.payload)) as? [String: Any],
            let path = payload["transcript_path"] as? String,
            path.hasPrefix("/"), path.hasSuffix(".jsonl")
        else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// The JSON object of a line that contains every one of `markers`; other lines are not parsed at all.
    static func object(_ line: Data, containing markers: [Data]) -> [String: Any]? {
        guard markers.allSatisfy({ line.range(of: $0) != nil }) else { return nil }
        return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    /// A context snapshot from token counts; the share is computed when both are known.
    static func usage(used: Int?, window: Int?) -> ContextUsage? {
        guard let used else { return nil }
        let percent = window.flatMap { $0 > 0 ? Double(used) / Double($0) * 100 : nil }
        return ContextUsage(usedTokens: used, windowTokens: window, usedPercent: percent, costUSD: nil)
    }

    static func integer(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue
    }
}
