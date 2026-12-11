import Foundation

/// How a split divides its area between its two parts (design §15.4).
///
/// The raw values are stored in the pane layout document; renaming one is a schema change.
public enum SplitAxis: String, Sendable, Equatable, Codable, CaseIterable {
    /// Side by side, a vertical divider between them (⌘D).
    case sideBySide
    /// One above the other, a horizontal divider between them (⌘⇧D).
    case stacked
}

/// One of the two parts of a split: a step on the way from the root of a pane tree to a node.
public enum PaneSide: Sendable, Equatable {
    /// The left or upper part.
    case first
    /// The right or lower part.
    case second
}

/// The share of a split its first part may take.
public enum PaneRatio {
    /// The shares a divider may reach: neither part gets less than a fifth.
    public static let range: ClosedRange<Double> = 0.2...0.8

    /// A ratio brought into ``range``; anything that is not a number becomes an even split.
    public static func clamped(_ ratio: Double) -> Double {
        guard ratio.isFinite else { return 0.5 }
        return min(max(ratio, range.lowerBound), range.upperBound)
    }
}

/// A tree of panes (design §15.4): a leaf shows one thing, a split divides its area between two trees.
///
/// The tree does not know what a leaf is. The UI uses the tabs of a group, the stored layout a
/// ``StoredPane``; a leaf is expected to occur once.
public indirect enum PaneNode<Leaf> {
    /// One pane.
    case leaf(Leaf)
    /// Two trees with a divider between them; `ratio` is the share of `first`.
    case split(axis: SplitAxis, ratio: Double, first: PaneNode, second: PaneNode)
}

extension PaneNode: Equatable where Leaf: Equatable {}
extension PaneNode: Sendable where Leaf: Sendable {}

extension PaneNode {
    /// The leaves in reading order: first before second, at every level.
    public var leaves: [Leaf] {
        switch self {
        case .leaf(let leaf): [leaf]
        case .split(_, _, let first, let second): first.leaves + second.leaves
        }
    }

    /// The number of panes.
    public var count: Int {
        switch self {
        case .leaf: 1
        case .split(_, _, let first, let second): first.count + second.count
        }
    }

    /// The tree with every leaf transformed. A leaf that maps to nil leaves the tree and its sibling
    /// takes the place of their split; nil when no leaf is left.
    public func compactMapLeaves<Other>(_ transform: (Leaf) -> Other?) -> PaneNode<Other>? {
        switch self {
        case .leaf(let leaf):
            return transform(leaf).map { .leaf($0) }
        case .split(let axis, let ratio, let first, let second):
            let (one, other) = (first.compactMapLeaves(transform), second.compactMapLeaves(transform))
            guard let one else { return other }
            guard let other else { return one }
            return .split(axis: axis, ratio: ratio, first: one, second: other)
        }
    }

    /// The tree with the divider of one split moved; the ratio is kept inside ``PaneRatio/range``.
    /// - Parameter path: the way from the root to the split; empty for the root. A path that does not
    ///   lead to a split changes nothing.
    public func settingRatio(_ ratio: Double, at path: some Collection<PaneSide>) -> PaneNode {
        guard case .split(let axis, let current, let first, let second) = self else { return self }
        guard let side = path.first else {
            return .split(axis: axis, ratio: PaneRatio.clamped(ratio), first: first, second: second)
        }
        let rest = path.dropFirst()
        switch side {
        case .first:
            return .split(axis: axis, ratio: current, first: first.settingRatio(ratio, at: rest), second: second)
        case .second:
            return .split(axis: axis, ratio: current, first: first, second: second.settingRatio(ratio, at: rest))
        }
    }
}

extension PaneNode where Leaf: Equatable {
    /// Whether a leaf is in the tree.
    public func contains(_ leaf: Leaf) -> Bool {
        switch self {
        case .leaf(let own): own == leaf
        case .split(_, _, let first, let second): first.contains(leaf) || second.contains(leaf)
        }
    }

    /// The tree with a pane split in two: `target` keeps the first half, `added` gets the second.
    /// A target that is not in the tree changes nothing.
    public func splitting(_ target: Leaf, axis: SplitAxis, adding added: Leaf) -> PaneNode {
        switch self {
        case .leaf(let own):
            guard own == target else { return self }
            return .split(axis: axis, ratio: 0.5, first: self, second: .leaf(added))
        case .split(let splitAxis, let ratio, let first, let second):
            return .split(
                axis: splitAxis, ratio: ratio,
                first: first.splitting(target, axis: axis, adding: added),
                second: second.splitting(target, axis: axis, adding: added))
        }
    }

    /// The tree without a leaf; its sibling takes the place of their split. Nil when it was the only leaf.
    public func removing(_ leaf: Leaf) -> PaneNode? {
        compactMapLeaves { $0 == leaf ? nil : $0 }
    }

    /// The tree with one leaf exchanged for another, in the same place.
    public func replacing(_ old: Leaf, with new: Leaf) -> PaneNode {
        compactMapLeaves { $0 == old ? new : $0 } ?? self
    }
}

// MARK: Stored form

private enum PaneNodeKeys: String, CodingKey {
    case pane, split
}

private enum PaneSplitKeys: String, CodingKey {
    case axis, ratio, first, second
}

/// `{ "pane": <leaf> }` or `{ "split": { "axis", "ratio", "first", "second" } }` (design §15.4).
extension PaneNode: Encodable where Leaf: Encodable {
    /// Encodes the tree.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: PaneNodeKeys.self)
        switch self {
        case .leaf(let leaf):
            try container.encode(leaf, forKey: .pane)
        case .split(let axis, let ratio, let first, let second):
            var split = container.nestedContainer(keyedBy: PaneSplitKeys.self, forKey: .split)
            try split.encode(axis, forKey: .axis)
            try split.encode(ratio, forKey: .ratio)
            try split.encode(first, forKey: .first)
            try split.encode(second, forKey: .second)
        }
    }
}

extension PaneNode: Decodable where Leaf: Decodable {
    /// Decodes a tree; a ratio outside ``PaneRatio/range`` is brought into it.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: PaneNodeKeys.self)
        if container.contains(.split) {
            let split = try container.nestedContainer(keyedBy: PaneSplitKeys.self, forKey: .split)
            self = .split(
                axis: try split.decode(SplitAxis.self, forKey: .axis),
                ratio: PaneRatio.clamped(try split.decode(Double.self, forKey: .ratio)),
                first: try split.decode(PaneNode.self, forKey: .first),
                second: try split.decode(PaneNode.self, forKey: .second))
        } else {
            self = .leaf(try container.decode(Leaf.self, forKey: .pane))
        }
    }
}
