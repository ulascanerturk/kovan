import SwiftUI

/// The profile's switch that lets the assistant's autopilot approve by typing into the terminal (ADR-0036
/// item 8): off unless ticked, and the hint says what is risky about it.
struct AutopilotKeystrokeToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kv: "accounts.form.autopilotKeystroke")
                    .font(KovanFont.interface(12.5, .medium))
                    .foregroundStyle(KovanColor.ink)
                Text(kv: "accounts.form.autopilotKeystroke.hint")
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
    }
}
