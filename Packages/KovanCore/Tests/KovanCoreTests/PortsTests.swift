import Foundation
import Testing

@testable import KovanCore

@Suite("Ports")
struct PortsTests {
    @Test("window frame encodes as {x,y,w,h}")
    func windowFrameJSON() throws {
        let frame = WindowFrame(x: 1, y: 2, width: 3, height: 4)
        let data = try JSONEncoder().encode(frame)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Double])
        #expect(object == ["x": 1, "y": 2, "w": 3, "h": 4])
        #expect(try JSONDecoder().decode(WindowFrame.self, from: data) == frame)
    }

    @Test("retention constants match the design")
    func retention() {
        #expect(AgentEventRetention.maxEventsPerSession == 500)
        #expect(AgentEventRetention.debugModeDuration == 86_400)
        #expect(AgentEventRecord.maxSummaryLength == 120)
        #expect(WorkspaceRecord.defaultSidebarWidth == 288)
    }
}
