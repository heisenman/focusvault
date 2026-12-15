import Foundation

/// The state of a link target, used to render internal links and task references safely.
public enum LinkTargetState: Equatable, Sendable {
    case available
    case archived
    case trashed
    case missing      // permanently deleted, or never restored

    /// Whether tapping the link should open the target.
    public var isNavigable: Bool { self == .available || self == .archived }

    public var badge: String? {
        switch self {
        case .available: nil
        case .archived: "Archived"
        case .trashed: "In Trash"
        case .missing: "Deleted"
        }
    }
}

public enum WikiLinks {
    /// An in-progress `[[query` the user is typing, for autocomplete.
    public struct ActiveQuery: Equatable, Sendable {
        /// Range (UTF-16 offsets) from the opening `[[` to the cursor — replaced on completion.
        public let range: NSRange
        public let query: String
    }

    /// Finds an unterminated `[[…` immediately before `cursor` (UTF-16 offset) on the same line.
    public static func activeQuery(in text: String, cursor: Int) -> ActiveQuery? {
        let ns = text as NSString
        guard cursor >= 2, cursor <= ns.length else { return nil }
        let prefix = ns.substring(to: cursor) as NSString
        let open = prefix.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let queryStart = open.location + 2
        let query = prefix.substring(from: queryStart)
        guard !query.contains("]"), !query.contains("\n"), !query.contains("["), query.count <= 100 else { return nil }
        return ActiveQuery(range: NSRange(location: open.location, length: cursor - open.location), query: query)
    }

    /// Plain-text `[[Title]]` occurrences (for pasted text / Markdown import), in order.
    public static func titles(in text: String) -> [String] {
        var out: [String] = []
        var rest = Substring(text)
        while let open = rest.range(of: "[[") {
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "]]") else { break }
            let title = after[..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            if !title.isEmpty, !title.contains("\n") { out.append(title) }
            rest = after[close.upperBound...]
        }
        return out
    }

    /// Ranks page titles for autocomplete: prefix matches first, then word-prefix, then substring.
    public static func rank<T>(_ candidates: [T], title: (T) -> String, query: String, limit: Int = 8) -> [T] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return Array(candidates.prefix(limit)) }
        func score(_ t: String) -> Int? {
            let l = t.lowercased()
            if l == q { return 0 }
            if l.hasPrefix(q) { return 1 }
            if l.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(q) }) { return 2 }
            if l.contains(q) { return 3 }
            return nil
        }
        var scored: [(item: T, score: Int, title: String)] = []
        for c in candidates {
            let t = title(c)
            if let s = score(t) { scored.append((item: c, score: s, title: t)) }
        }
        scored.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
        return scored.prefix(limit).map(\.item)
    }
}

/// Computes the set of `PageLink` rows a page should have, given its blocks, so the
/// persisted link table can be diffed instead of rebuilt.
public enum LinkSync {
    public struct Diff: Equatable, Sendable {
        public var toInsert: Set<UUID>
        public var toDelete: Set<UUID>
    }

    public static func diff(existingTargets: Set<UUID>, blocks: [Block], selfID: UUID) -> Diff {
        var desired = BlockDocument.linkedPageIDs(blocks)
        desired.remove(selfID)
        return Diff(toInsert: desired.subtracting(existingTargets), toDelete: existingTargets.subtracting(desired))
    }
}
