import Foundation
import Testing

@testable import KovanCore

@Suite("Stored pane layout")
struct StoredPaneLayoutTests {
    private let group = GroupID()
    private let one = SessionID()
    private let two = SessionID()

    private var layout: StoredPaneLayout {
        StoredPaneLayout(groups: [
            group: StoredGroupPanes(
                root: .split(
                    axis: .sideBySide, ratio: 0.4, first: .leaf(StoredPane(session: one)),
                    second: .leaf(StoredPane(session: two))),
                focus: StoredPane(session: two))
        ])
    }

    @Test("a layout survives its document")
    func roundTrip() throws {
        let decoded = try #require(StoredPaneLayout.decode(try layout.encoded()))
        #expect(decoded == layout)
        #expect(decoded.groups[group]?.focus?.sessionID == two)
        #expect(!decoded.isEmpty)
        #expect(StoredPaneLayout().isEmpty)
    }

    @Test("the document carries its version and names every pane's kind")
    func document() throws {
        let object = try JSONSerialization.jsonObject(with: try layout.encoded()) as? [String: Any]
        #expect(object?["v"] as? Int == StoredPaneLayout.currentVersion)
        let groups = object?["groups"] as? [String: Any]
        #expect(groups?.keys.map { $0 } == [group.raw.uuidString])
        let text = try #require(String(bytes: try layout.encoded(), encoding: .utf8))
        #expect(text.contains(#""kind":"session""#))
        #expect(text.contains(one.raw.uuidString))
    }

    @Test("the same layout always gives the same bytes")
    func stable() throws {
        #expect(try layout.encoded() == (try layout.encoded()))
    }

    @Test(
        "what is not a layout of this version is not read",
        arguments: [
            "",
            "not json",
            "[]",
            #"{"groups":{}}"#,
            #"{"v":2,"groups":{}}"#,
            #"{"v":1,"groups":{"x":{"root":{"pane":{"kind":"session"}}}}}"#,
            #"{"v":1,"groups":{"x":{"root":{"split":{"axis":"sideBySide"}}}}}"#,
        ])
    func refused(text: String) {
        #expect(StoredPaneLayout.decode(Data(text.utf8)) == nil)
    }

    @Test("a pane of a kind this version does not know is kept as it is, without a session")
    func unknownKind() throws {
        let id = UUID()
        let text = """
            {"v":1,"groups":{"\(group.raw.uuidString)":{"root":{"split":{"axis":"stacked","ratio":0.5,
            "first":{"pane":{"kind":"session","id":"\(one.raw.uuidString)"}},
            "second":{"pane":{"kind":"browser","id":"\(id.uuidString)"}}}}}}}
            """
        let decoded = try #require(StoredPaneLayout.decode(Data(text.utf8)))
        let panes = try #require(decoded.groups[group]).root.leaves
        #expect(panes.map(\.kind) == ["session", "browser"])
        #expect(panes.map(\.sessionID) == [one, nil])
        #expect(decoded.groups[group]?.focus == nil)
    }

    @Test("a group whose key is not an identifier is skipped; the others are read")
    func foreignKey() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: try layout.encoded()) as? [String: Any])
        var groups = try #require(object["groups"] as? [String: Any])
        groups["not-a-uuid"] = groups[group.raw.uuidString]
        object["groups"] = groups
        let decoded = try #require(StoredPaneLayout.decode(try JSONSerialization.data(withJSONObject: object)))
        #expect(Array(decoded.groups.keys) == [group])
    }
}
