import AppKit
import KovanUI

/// The autopilot's menu commands and launch modes for captures.
extension AppDelegate {
    /// Opens the autopilot's decision log screen (File menu).
    @objc func openAutopilotDecisions(_ sender: Any?) {
        model?.openAutopilotDecisions()
    }

    /// Turns the assistant's autopilot off at once (File menu, ⌃⌘.).
    @objc func stopAutopilot(_ sender: Any?) {
        model?.stopAutopilotNow()
    }

    /// `KOVAN_DEMO_AUTOPILOT=1`: the autopilot is on, one group paused and one waiting for the user (for captures).
    func showAutopilotMarksForCapture(in model: AppModel) {
        if ProcessInfo.processInfo.environment["KOVAN_DEMO_AUTOPILOT"] == "1" {
            DemoWorkspace.showAutopilotMarks(in: model)
        }
    }

    /// `KOVAN_OPEN_AUTOPILOT_RULES=1` and `KOVAN_OPEN_DECISIONS=1`: open the rules screen of the group in front, or
    /// the decision log, once the demo sessions or the restored ones are there.
    func openAutopilotScreensForCapture(of model: AppModel, in controller: MainWindowController, launchMode: LaunchMode)
    {
        guard launchMode.opensAutopilotRules || launchMode.opensAutopilotDecisions else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if launchMode.opensAutopilotDecisions { controller.openAutopilotDecisions() }
            if launchMode.opensAutopilotRules, let group = model.activeGroup?.id {
                controller.openAutopilotRules(group: group)
            }
        }
    }
}
