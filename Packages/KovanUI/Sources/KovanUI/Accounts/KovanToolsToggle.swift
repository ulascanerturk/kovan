import KovanCore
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

/// The profile's switches for the third-party device servers (ADR-0032): off unless the user ticks them,
/// and the hint says what ticking means — someone else's code, fetched and run when an agent starts.
struct DeviceToolsToggles: View {
    @Binding var selection: Set<DeviceTool>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(DeviceTool.allCases, id: \.self) { tool in
                Toggle(
                    isOn: Binding(
                        get: { selection.contains(tool) },
                        set: { isOn in
                            if isOn { selection.insert(tool) } else { selection.remove(tool) }
                        })
                ) {
                    Text(kv: tool.titleKey)
                        .font(KovanFont.interface(12.5, .medium))
                        .foregroundStyle(KovanColor.ink)
                }
                .toggleStyle(.checkbox)
            }
            Text(kv: "accounts.form.deviceTools.hint")
                .font(KovanFont.interface(11.5))
                .foregroundStyle(KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension DeviceTool {
    /// The String Catalog key of the tool's name in the profile form.
    var titleKey: String {
        switch self {
        case .mobileBuild: "accounts.form.deviceTools.mobileBuild"
        case .mobile: "accounts.form.deviceTools.mobile"
        }
    }
}
