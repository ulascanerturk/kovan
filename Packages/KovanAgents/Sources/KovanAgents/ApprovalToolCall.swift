import CryptoKit
import Foundation
import KovanCore

/// Builds the structured `ToolCall` of a hook payload (design §10.1): of an approval request, and — with the same
/// code, so that the two can be compared — of the events that say a tool is about to run and has run.
///
/// The kind comes from the adapter's own tool-name table; everything else is read tolerantly from
/// `tool_input` and the payload's `cwd`: a field of the wrong type is ignored.
enum ApprovalToolCall {
    /// The `tool_input` keys that name a target path, in the order they are taken.
    private static let pathKeys = ["file_path", "path", "notebook_path"]

    /// The `tool_input` keys that change nothing about what the decision rests on, per kind. Any other key sets
    /// `hasUnrecognizedInput`: an option such as `run_in_background` or `dangerouslyDisableSandbox` changes what the
    /// call does, and a search pattern means the tool searches instead of reading one file.
    /// `patch` and `input` are deliberately not listed for edits: a Codex `apply_patch` may carry the whole patch (and
    /// so other files than `path`) there. They stay unrecognised, and so asked, until a real payload is recorded.
    private static let harmlessKeys: [ToolKind: Set<String>] = [
        .shell: ["command", "description", "timeout"],
        .edit: [
            "file_path", "path", "notebook_path", "content", "old_string", "new_string", "replace_all", "edits",
            "new_source", "cell_id", "cell_type", "edit_mode",
        ],
        .read: ["file_path", "path", "notebook_path", "offset", "limit", "pages"],
    ]

    static func make(_ payload: [String: Any], kind: ToolKind) -> ToolCall {
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        var paths: [String] = []
        for key in pathKeys {
            if let path = input[key] as? String, !path.isEmpty, !paths.contains(path) { paths.append(path) }
        }
        // Network, MCP and unknown tools are asked by kind; the flag matters for the kinds that can be approved.
        // A payload without a string `cwd` does not say where the call runs: it is not taken to run in the project.
        let hasDirectory = payload["cwd"] is String
        let unrecognized = harmlessKeys[kind].map { !hasDirectory || !Set(input.keys).isSubset(of: $0) } ?? false
        return ToolCall.make(
            kind: kind, command: kind == .shell ? input["command"] as? String : nil, paths: paths,
            workingDirectory: payload["cwd"] as? String, hasUnrecognizedInput: unrecognized,
            inputDigest: inputDigest(payload["tool_input"]))
    }

    /// The `tool_input` keys left out of the digest. Codex adds `description` — the question it asks the user — to
    /// the input of a `PermissionRequest` only; the same call's `PreToolUse` and `PostToolUse` do not carry it
    /// (recorded payloads of `codex/0.175.0`).
    private static let undigestedKeys: Set<String> = ["description"]

    /// `sha256:` and the hex digest of the tool input written as JSON with sorted keys, without
    /// ``undigestedKeys``. Nil when the payload carries no input object. Only the digest is kept: it tells one
    /// call of a tool from another without holding a file's content, a URL or an MCP tool's arguments.
    static func inputDigest(_ toolInput: Any?) -> String? {
        guard var input = toolInput as? [String: Any] else { return nil }
        for key in undigestedKeys { input[key] = nil }
        guard JSONSerialization.isValidJSONObject(input),
            let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
        else { return nil }
        return "sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
