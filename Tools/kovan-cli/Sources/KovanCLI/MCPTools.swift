import Foundation
import KovanCore

/// An argument of a tool call that cannot be used.
struct MCPArgumentError: Error, Equatable {
    var message: String
}

/// One tool of `kovan mcp`: a `kovan` command under a name of its own (ADR-0030).
struct MCPTool {
    /// One argument of a tool.
    struct Parameter {
        var name: String
        /// The JSON type: `string`, `boolean` or `number`.
        var type: String
        var description: String
        var isRequired = false
        /// The values a string may have, when they are few.
        var choices: [String] = []
    }

    /// The tool's name.
    var name: String
    /// What the tool does, for the agent.
    var description: String
    /// The control command the tool sends.
    var command: String
    /// The arguments the tool takes.
    var parameters: [Parameter] = []
    /// The fields the command gets besides the arguments, such as a browser action.
    var fixed: [String: ControlValue] = [:]
    /// Arguments whose field has another name than the argument.
    var renamed: [String: String] = [:]

    /// The tool as `tools/list` describes it.
    var definition: [String: Any] {
        var properties: [String: Any] = [:]
        for parameter in parameters {
            var schema: [String: Any] = ["type": parameter.type, "description": parameter.description]
            if !parameter.choices.isEmpty { schema["enum"] = parameter.choices }
            properties[parameter.name] = schema
        }
        return [
            "name": name, "description": description,
            "inputSchema": [
                "type": "object", "properties": properties,
                "required": parameters.filter(\.isRequired).map(\.name),
            ],
        ]
    }

    /// The fields of the control request for the arguments of a call. Unknown arguments are ignored; a
    /// missing required one or one of the wrong type is refused. The bridge checks the rest.
    /// - Parameter currentDirectory: where `new_tab` opens when no directory is given.
    func fields(_ arguments: [String: Any], _ currentDirectory: String) throws(MCPArgumentError) -> [String:
        ControlValue]
    {
        var fields = fixed
        for parameter in parameters {
            guard let value = arguments[parameter.name], !(value is NSNull) else {
                if parameter.isRequired { throw MCPArgumentError(message: "\(name) needs \(parameter.name)") }
                continue
            }
            let field = renamed[parameter.name] ?? parameter.name
            switch parameter.type {
            case "boolean":
                guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                    throw MCPArgumentError(message: "\(parameter.name) is true or false")
                }
                fields[field] = .flag(number.boolValue)
            case "number":
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
                    throw MCPArgumentError(message: "\(parameter.name) is a number")
                }
                fields[field] = .text(String(number.doubleValue))
            default:
                guard let text = value as? String else {
                    throw MCPArgumentError(message: "\(parameter.name) is text")
                }
                fields[field] = .text(text)
            }
        }
        // Like the command line: a new tab opens where the caller is unless it says otherwise.
        if command == "new", fields["cwd"] == nil { fields["cwd"] = .text(currentDirectory) }
        return fields
    }
}

extension MCPTool {
    private static func browser(
        _ action: String, _ description: String, _ parameters: [Parameter] = [], renamed: [String: String] = [:]
    ) -> MCPTool {
        MCPTool(
            name: "browser_\(action)", description: description, command: "browser", parameters: parameters,
            fixed: ["action": .text(action)], renamed: renamed)
    }

    private static let reference = Parameter(
        name: "ref", type: "string", description: "A reference of a snapshot, like e12.", isRequired: true)
    private static let snapshot = Parameter(
        name: "snapshot", type: "boolean",
        description: "Also return the page as it is afterwards; saves a browser_snapshot call.")
    private static let accept = Parameter(
        name: "accept", type: "boolean",
        description: "Accept a confirm or prompt the page asks; without it, it is dismissed and reported.")

    /// The tools, in the order they are listed.
    static let all: [MCPTool] = browserTools + sessionTools

    private static let browserTools: [MCPTool] = [
        browser(
            "open",
            "Show this session's browser pane beside the terminal and load a page served from this computer. "
                + "Give the dev server's port or a localhost address; without one the open page stays.",
            [
                Parameter(
                    name: "address", type: "string",
                    description: "A port (3000) or an address on this computer (localhost:5173/settings)."),
                Parameter(name: "new_tab", type: "boolean", description: "Open it in a new tab and work on there."),
                snapshot,
            ], renamed: ["new_tab": "newTab"]),
        browser(
            "snapshot",
            "Read your current page as a tree of roles, names and states. Interactive elements and landmarks carry "
                + "[ref=e…]. An element keeps its reference until the page is loaded anew.",
            [
                Parameter(
                    name: "ref", type: "string",
                    description: "Read only what is inside this element, for example a form or a dialog.")
            ]),
        browser(
            "click", "Click an element of a snapshot. Says when a new tab opened or the page moved.",
            [reference, snapshot, accept]),
        browser(
            "fill",
            "Fill a text field, choose an option of a select (by its text or value) or fill an editable region. "
                + "Checkboxes and buttons are clicked instead.",
            [
                reference,
                Parameter(name: "text", type: "string", description: "The text to put in.", isRequired: true),
                Parameter(name: "submit", type: "boolean", description: "Send the field's form afterwards."),
                snapshot, accept,
            ]),
        browser(
            "press", "Press a key on an element, or on the one that has the focus.",
            [
                Parameter(
                    name: "key", type: "string",
                    description: "A character, or Enter, Tab, Escape, Space, Backspace, Delete, ArrowUp, ArrowDown, "
                        + "ArrowLeft, ArrowRight, Home, End, PageUp, PageDown; with Control+, Shift+, Alt+ or Meta+ "
                        + "in front.", isRequired: true),
                Parameter(name: "ref", type: "string", description: "The element; the focused one by default."),
                snapshot, accept,
            ]),
        browser(
            "wait",
            "Wait until the page shows a text, no longer shows it, or its address contains a part; with no "
                + "condition, until it finished loading. Give at most one condition.",
            [
                Parameter(name: "text", type: "string", description: "A text the page should show."),
                Parameter(name: "gone", type: "string", description: "A text the page should no longer show."),
                Parameter(name: "url", type: "string", description: "A part the address should contain."),
                Parameter(name: "timeout", type: "number", description: "Seconds to wait: 5 by default, at most 8."),
                snapshot,
            ]),
        browser("reload", "Load your current page again, for example after a code change.", [snapshot]),
        browser("back", "Go to the page before.", [snapshot]),
        browser(
            "console",
            "Read your current page's console output and uncaught errors since it was loaded. Look here when "
                + "something does not work."),
        browser(
            "screenshot",
            "Take a picture of the visible part of your current page, to check how it looks. To read or act on the "
                + "page use browser_snapshot."),
        browser(
            "tabs",
            "List the browser's tabs: yours is marked [current], the one the user looks at [shown]. Tabs on sites "
                + "outside this computer are listed without their address."),
        browser(
            "tab", "Switch to another tab of browser_tabs and show it.",
            [
                Parameter(name: "tab", type: "string", description: "The tab's name, like t2.", isRequired: true),
                snapshot,
            ]),
        browser(
            "close",
            "Close your current tab, or the named one. With the last one the pane closes and cookies are gone.",
            [Parameter(name: "tab", type: "string", description: "The tab's name, like t2.")]),
    ]

    private static let sessionTools: [MCPTool] = [
        MCPTool(
            name: "new_tab",
            description: "Open a shell tab, or an agent tab of an account profile, in this session's tab group.",
            command: "new",
            parameters: [
                Parameter(
                    name: "profile", type: "string", description: "An account profile's name; none opens a shell."),
                Parameter(name: "model", type: "string", description: "A model for the profile, like opus."),
                Parameter(
                    name: "split", type: "string", description: "Open it in a pane beside this one.",
                    choices: ["right", "down"]),
                Parameter(name: "cwd", type: "string", description: "The directory; this one by default."),
                Parameter(name: "background", type: "boolean", description: "Do not bring the new tab to the front."),
            ]),
        MCPTool(
            name: "notify",
            description: "Post a notification for this session; a click leads the user back to it.",
            command: "notify",
            parameters: [
                Parameter(name: "message", type: "string", description: "What to say.", isRequired: true),
                Parameter(name: "title", type: "string", description: "A short title; the session's by default."),
            ],
            renamed: ["message": "body"]),
        MCPTool(
            name: "set_purpose",
            description: "Set this tab's purpose (its icon), or hand it back to automatic classification.",
            command: "purpose",
            parameters: [
                Parameter(
                    name: "purpose", type: "string", description: "The purpose, or auto.", isRequired: true,
                    choices: Purpose.allCases.map(\.rawValue) + ["auto"])
            ]),
        MCPTool(
            name: "status", description: "Say whether this agent runs in a Kovan session, and which one.",
            command: "status"),
    ]
}
