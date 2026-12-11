import Foundation
import Testing

@testable import KovanCore

@Suite("Pane tree")
struct PaneNodeTests {
    private typealias Tree = PaneNode<String>

    /// `a | (b / c)`: a beside a stack of b over c.
    private let tree: Tree = .split(
        axis: .sideBySide, ratio: 0.5, first: .leaf("a"),
        second: .split(axis: .stacked, ratio: 0.3, first: .leaf("b"), second: .leaf("c")))

    @Test("leaves come in reading order and are counted")
    func leaves() {
        #expect(tree.leaves == ["a", "b", "c"])
        #expect(tree.count == 3)
        #expect(tree.contains("c"))
        #expect(!tree.contains("d"))
        #expect(Tree.leaf("a").leaves == ["a"])
    }

    @Test(
        "splitting a pane keeps it in the first half and puts the new one in the second",
        arguments: [
            ("a", SplitAxis.stacked, ["a", "x", "b", "c"]),
            ("b", SplitAxis.sideBySide, ["a", "b", "x", "c"]),
            ("c", SplitAxis.stacked, ["a", "b", "c", "x"]),
        ])
    func splitting(target: String, axis: SplitAxis, expected: [String]) {
        let split = tree.splitting(target, axis: axis, adding: "x")
        #expect(split.leaves == expected)
        #expect(split.count == 4)
    }

    @Test("the new split is even and has the asked axis; the others keep theirs")
    func splittingShape() {
        let split = Tree.leaf("a").splitting("a", axis: .stacked, adding: "b")
        #expect(split == .split(axis: .stacked, ratio: 0.5, first: .leaf("a"), second: .leaf("b")))
        guard case .split(let axis, let ratio, _, _) = tree.splitting("c", axis: .sideBySide, adding: "x") else {
            Issue.record("the root is no longer a split")
            return
        }
        #expect(axis == .sideBySide)
        #expect(ratio == 0.5)
    }

    @Test("splitting a pane that is not there changes nothing")
    func splittingUnknown() {
        #expect(tree.splitting("zz", axis: .stacked, adding: "x") == tree)
    }

    @Test("removing a pane lets its sibling take the place of their split")
    func removing() {
        #expect(tree.removing("a") == .split(axis: .stacked, ratio: 0.3, first: .leaf("b"), second: .leaf("c")))
        #expect(
            tree.removing("b") == .split(axis: .sideBySide, ratio: 0.5, first: .leaf("a"), second: .leaf("c")))
        #expect(tree.removing("zz") == tree)
        #expect(Tree.leaf("a").removing("a") == nil)
    }

    @Test("replacing a pane keeps its place")
    func replacing() {
        #expect(tree.replacing("b", with: "x").leaves == ["a", "x", "c"])
        #expect(tree.replacing("zz", with: "x") == tree)
    }

    @Test("a divider is found by the way to its split")
    func ratioAtPath() {
        guard case .split(_, let root, _, .split(_, let inner, _, _)) = tree.settingRatio(0.7, at: [PaneSide]())
        else {
            Issue.record("the shape changed")
            return
        }
        #expect(root == 0.7)
        #expect(inner == 0.3, "the other divider stays")

        guard case .split(_, let outer, _, .split(_, let moved, _, _)) = tree.settingRatio(0.6, at: [.second]) else {
            Issue.record("the shape changed")
            return
        }
        #expect(outer == 0.5)
        #expect(moved == 0.6)
    }

    @Test("a way that leads to a pane, or nowhere, moves nothing")
    func ratioAtWrongPath() {
        #expect(tree.settingRatio(0.7, at: [.first]) == tree)
        #expect(tree.settingRatio(0.7, at: [.second, .first]) == tree)
        #expect(Tree.leaf("a").settingRatio(0.7, at: [PaneSide]()) == .leaf("a"))
    }

    @Test(
        "a ratio stays between a fifth and four fifths",
        arguments: [(0.05, 0.2), (0.2, 0.2), (0.65, 0.65), (3.0, 0.8), (-1.0, 0.2), (Double.nan, 0.5)])
    func clamped(ratio: Double, expected: Double) {
        #expect(PaneRatio.clamped(ratio) == expected)
        guard case .split(_, let stored, _, _) = tree.settingRatio(ratio, at: [PaneSide]()) else { return }
        #expect(stored == expected)
    }

    @Test("mapping the panes drops those that map to nothing and closes the tree over them")
    func compactMap() {
        let numbers = tree.compactMapLeaves { $0 == "b" ? nil : $0.count }
        #expect(numbers == .split(axis: .sideBySide, ratio: 0.5, first: .leaf(1), second: .leaf(1)))
        #expect(tree.compactMapLeaves { _ in String?.none } == nil)
        #expect(tree.compactMapLeaves { $0.uppercased() }?.leaves == ["A", "B", "C"])
    }

    @Test("a tree survives its stored form")
    func codable() throws {
        let data = try JSONEncoder().encode(tree)
        #expect(try JSONDecoder().decode(Tree.self, from: data) == tree)
    }

    @Test("the stored form names panes and splits, and the axis by its raw value")
    func storedShape() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let small: Tree = .split(axis: .stacked, ratio: 0.25, first: .leaf("a"), second: .leaf("b"))
        let text = try #require(String(bytes: try encoder.encode(small), encoding: .utf8))
        #expect(text == #"{"split":{"axis":"stacked","first":{"pane":"a"},"ratio":0.25,"second":{"pane":"b"}}}"#)
    }

    @Test("a stored ratio outside the limits is brought back in; an unknown axis is refused")
    func decoding() throws {
        let wide = #"{"split":{"axis":"sideBySide","ratio":0.99,"first":{"pane":"a"},"second":{"pane":"b"}}}"#
        let decoded = try JSONDecoder().decode(Tree.self, from: Data(wide.utf8))
        #expect(decoded == .split(axis: .sideBySide, ratio: 0.8, first: .leaf("a"), second: .leaf("b")))

        let diagonal = #"{"split":{"axis":"diagonal","ratio":0.5,"first":{"pane":"a"},"second":{"pane":"b"}}}"#
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Tree.self, from: Data(diagonal.utf8)) }
    }
}
