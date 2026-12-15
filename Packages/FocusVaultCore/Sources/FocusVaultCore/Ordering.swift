import Foundation

/// Manual ordering with fractional sort keys. Inserting between two items takes the midpoint,
/// so a reorder normally writes a single row. When keys get too close, `rebalance` renumbers.
public enum Ordering {
    public static let step: Double = 1024
    public static let minimumGap: Double = 1e-6

    /// Key for an item placed between `before` and `after` (either may be nil for list ends).
    public static func key(between before: Double?, and after: Double?) -> Double {
        switch (before, after) {
        case (nil, nil): return step
        case let (b?, nil): return b + step
        case let (nil, a?): return a - step
        case let (b?, a?): return (b + a) / 2
        }
    }

    /// Whether the neighbour keys are too close to bisect safely.
    public static func needsRebalance(before: Double?, after: Double?) -> Bool {
        guard let before, let after else { return false }
        return abs(after - before) < minimumGap * 2
    }

    /// Evenly spaced keys for `count` items in their current order.
    public static func rebalanced(count: Int) -> [Double] {
        (0..<count).map { Double($0 + 1) * step }
    }

    /// Computes the new key for moving the item at `source` to `destination` in an array of keys
    /// already sorted ascending (destination uses SwiftUI `onMove` semantics: index in the
    /// array *before* removal). Returns nil if the list must be rebalanced first.
    public static func keyForMove(keys: [Double], from source: Int, to destination: Int) -> Double? {
        guard keys.indices.contains(source) else { return nil }
        var remaining = keys
        remaining.remove(at: source)
        let insertIndex = destination > source ? destination - 1 : destination
        let clamped = min(max(insertIndex, 0), remaining.count)
        let before = clamped > 0 ? remaining[clamped - 1] : nil
        let after = clamped < remaining.count ? remaining[clamped] : nil
        if needsRebalance(before: before, after: after) { return nil }
        return key(between: before, and: after)
    }

    /// Key for appending to the end of a list.
    public static func keyForAppend(after last: Double?) -> Double { key(between: last, and: nil) }

    /// Key for inserting at the top of a list.
    public static func keyForPrepend(before first: Double?) -> Double { key(between: nil, and: first) }
}
