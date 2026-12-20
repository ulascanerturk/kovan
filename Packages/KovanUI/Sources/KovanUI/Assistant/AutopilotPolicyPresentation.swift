import KovanCore

extension AutopilotRuleSet {
    /// The name of the rule set, in the user's language.
    var title: String { Strings.text("autopilot.ruleSet.\(rawValue)") }

    /// The name in a given language (tests).
    func title(language: String) -> String { Strings.text("autopilot.ruleSet.\(rawValue)", language: language) }

    /// What the rule set lets the autopilot do, in one sentence.
    var summary: String { Strings.text("autopilot.ruleSet.\(rawValue).summary") }
}

extension PolicyRule {
    /// The String Catalog key of the one-line reason.
    var reasonKey: String { "autopilot.rule.\(rawValue)" }

    /// The reason, in the user's language.
    var reason: String { Strings.text(reasonKey) }
}

extension PolicyVerdict {
    /// The value of the `policy` attribute of the assistant's `<approval>` element.
    public var policyAttribute: String {
        switch self {
        case .allow: "allow"
        case .ask: "ask"
        case .unrestricted: "free"
        }
    }
}
