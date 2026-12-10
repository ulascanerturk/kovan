import Testing

@testable import KovanUI

/// The double click on the custom title bar follows the system setting, as the system title bar does.
struct TitlebarDoubleClickTests {
    @Test(arguments: [
        ("Maximize", TitlebarDoubleClickAction.zoom),
        ("Fill", .zoom),
        ("Minimize", .minimize),
        ("None", .none),
        ("unexpected", .zoom),
    ])
    func mapsTheSystemPreference(_ preference: String, _ expected: TitlebarDoubleClickAction) {
        #expect(TitlebarDoubleClickAction(preference: preference) == expected)
    }

    @Test func unsetPreferenceZooms() {
        #expect(TitlebarDoubleClickAction(preference: nil) == .zoom)
    }
}
