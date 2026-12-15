import SwiftUI

/// The profile's switch for giving its agents the `kovan` commands as tools (ADR-0030): the browser pane,
/// tabs, notifications. The tools are handed to the CLI when Kovan starts it; nothing is installed.
struct KovanToolsToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kv: "accounts.form.kovanTools")
                    .font(KovanFont.interface(12.5, .medium))
                    .foregroundStyle(KovanColor.ink)
                Text(kv: "accounts.form.kovanTools.hint")
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
    }
}
