import AppKit
import SwiftUI

/// The note under a local model's name (ADR-0022): what is wrong with its context, and the command that
/// loads it with enough, ready to copy.
struct LocalModelAdviceView: View {
    let advice: LocalModelAdvice
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: advice.text)
                .font(KovanFont.interface(11.5))
                .foregroundStyle(advice.isWarning ? KovanColor.statusWaiting : KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            if let command = advice.command {
                HStack(spacing: 8) {
                    Text(verbatim: command)
                        .font(KovanFont.mono(11.5))
                        .foregroundStyle(KovanColor.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                        copied = true
                    } label: {
                        Text(kv: copied ? "accounts.local.context.copied" : "accounts.local.context.copy")
                    }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
