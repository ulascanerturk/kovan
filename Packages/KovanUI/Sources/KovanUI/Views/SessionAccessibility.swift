import KovanCore

/// The sentence VoiceOver reads for a session, the same on its sidebar row and its tab (design §15.18).
enum SessionAccessibility {
    /// "Checkout refactor, Şirket hesabı, Claude Opus 5.5, çalışıyor", then an unread completion and the context.
    @MainActor
    static func label(of session: SessionRuntime, account: AccountProfile?) -> String {
        var parts = [session.meta.title]
        if let account { parts.append(Strings.format("a11y.account", account.displayName)) }
        if let model = session.meta.modelDisplayName { parts.append(model) }
        parts.append(Strings.text(session.status.labelKey))
        // The other marks repeat what the status already says.
        if AttentionMark(session) == .unreadCompletion {
            parts.append(Strings.text(AttentionMark.unreadCompletion.labelKey))
        }
        parts += SessionContextPresentation.accessibility(session.context)
        return parts.joined(separator: ", ")
    }
}
