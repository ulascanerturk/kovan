import Foundation
import Testing

@testable import KovanCore

@Suite("A session's project")
struct SessionProjectTests {
    private func meta(launch: URL?, hasNoProject: Bool = false) -> SessionMeta {
        SessionMeta(
            id: SessionID(), groupID: GroupID(), title: "t", workingDirectory: URL(fileURLWithPath: "/tmp/a"),
            launchDirectory: launch, hasNoProject: hasNoProject, createdAt: Date(), lastActivityAt: Date())
    }

    @Test("unknown by default; a deliberate 'no project' keeps no directory")
    func states() {
        let unknown = meta(launch: nil)
        #expect(unknown.launchDirectory == nil && !unknown.hasNoProject)
        let none = meta(launch: URL(fileURLWithPath: "/tmp/p"), hasNoProject: true)
        #expect(none.launchDirectory == nil && none.hasNoProject)
        let known = meta(launch: URL(fileURLWithPath: "/tmp/p"))
        #expect(known.launchDirectory?.path == "/tmp/p" && !known.hasNoProject)
    }
}
