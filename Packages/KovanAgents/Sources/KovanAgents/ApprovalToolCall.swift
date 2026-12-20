import Foundation
import KovanCore

/// Builds the structured `ToolCall` of an approval request from a hook payload (design §10.1).
///
/// The kind comes from the adapter's own tool-name table; everything else is read tolerantly from
/// `tool_input` and the payload's `cwd`: a field of the wrong type is ignored.
enum ApprovalToolCall {
    /// The `tool_input` keys that name a target path, in the order they are taken.
    private static let pathKeys = ["file_path", "path", "notebook_path"]

    static func make(_ payload: [String: Any], kind: ToolKind) -> ToolCall {
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        var paths: [String] = []
        for key in pathKeys {
            if let path = input[key] as? String, !path.isEmpty, !paths.contains(path) { paths.append(path) }
        }
        return ToolCall.make(
            kind: kind, command: kind == .shell ? input["command"] as? String : nil, paths: paths,
            workingDirectory: payload["cwd"] as? String)
    }
}
