import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

public enum SearchKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case task, page, project, attachment
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .task: "Tasks"
        case .page: "Pages"
        case .project: "Projects"
        case .attachment: "Files"
        }
    }
}

/// One indexable record. The index is *derived data*: it can always be rebuilt from SwiftData
/// and the attachment files, so it lives outside device backups and outside .focusvaultbackup.
public struct SearchDocument: Equatable, Sendable {
    public var id: UUID
    public var kind: SearchKind
    public var title: String
    public var body: String
    public var tags: String
    /// Optional: owning record (e.g. a subtask's root task, a file's page) for navigation.
    public var parentID: UUID?
    public var isArchived: Bool

    public init(id: UUID, kind: SearchKind, title: String, body: String = "", tags: String = "",
                parentID: UUID? = nil, isArchived: Bool = false) {
        self.id = id; self.kind = kind; self.title = title; self.body = body; self.tags = tags
        self.parentID = parentID; self.isArchived = isArchived
    }

    /// Content fingerprint used to skip unchanged documents during incremental indexing.
    var fingerprint: String {
        Checksum.sha256Hex(Data("\(kind.rawValue)\u{1}\(title)\u{1}\(body)\u{1}\(tags)\u{1}\(parentID?.uuidString ?? "")\u{1}\(isArchived)".utf8))
    }
}

public struct SearchHit: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var kind: SearchKind
    public var title: String
    /// Snippet with matches wrapped in `SearchHit.highlightStart` / `highlightEnd`.
    public var snippet: String
    public var parentID: UUID?
    public var isArchived: Bool
    public var rank: Double

    public static let highlightStart: Character = "\u{2}"
    public static let highlightEnd: Character = "\u{3}"

    /// Splits a marked string into (text, isHighlighted) segments for rendering.
    public static func segments(_ marked: String) -> [(text: String, highlighted: Bool)] {
        var out: [(String, Bool)] = []
        var current = ""
        var on = false
        for ch in marked {
            if ch == highlightStart || ch == highlightEnd {
                if !current.isEmpty { out.append((current, on)) }
                current = ""
                on = ch == highlightStart
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { out.append((current, on)) }
        return out
    }
}

public enum SearchIndexError: Error, LocalizedError {
    case sqlite(code: Int32, message: String)
    public var errorDescription: String? {
        if case .sqlite(let code, let message) = self { return "Search index error \(code): \(message)" }
        return nil
    }
}

/// SQLite FTS5 full-text index. An actor, so all access is serialized and off the main thread.
public actor SearchIndex {
    public static let schemaVersion = 1

    /// Owns the connection; closes it on deinit. Only ever touched from inside the actor.
    private final class Connection: @unchecked Sendable {
        let pointer: OpaquePointer
        init(_ p: OpaquePointer) { pointer = p }
        deinit { sqlite3_close(pointer) }
    }
    private let connection: Connection
    private var db: OpaquePointer? { connection.pointer }

    /// `url == nil` creates an in-memory index (tests, previews).
    public init(url: URL?) throws {
        var handle: OpaquePointer?
        let path = url?.path ?? ":memory:"
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            sqlite3_close(handle)
            throw SearchIndexError.sqlite(code: rc, message: msg)
        }
        connection = Connection(handle)
        try Self.exec(handle, "PRAGMA journal_mode=WAL;")
        try Self.migrate(handle)
    }

    private static func migrate(_ db: OpaquePointer) throws {
        let version = try scalarInt(db, "PRAGMA user_version;")
        if version < schemaVersion {
            try exec(db, """
            DROP TABLE IF EXISTS docs; DROP TABLE IF EXISTS doc_meta;
            CREATE VIRTUAL TABLE docs USING fts5(
                id UNINDEXED, kind UNINDEXED, title, body, tags,
                tokenize = 'unicode61 remove_diacritics 2'
            );
            CREATE TABLE doc_meta(
                id TEXT PRIMARY KEY, kind TEXT NOT NULL, fingerprint TEXT NOT NULL,
                parent_id TEXT, archived INTEGER NOT NULL DEFAULT 0, rowid_ref INTEGER NOT NULL
            );
            PRAGMA user_version = \(schemaVersion);
            """)
        }
    }

    // MARK: Writing

    /// Inserts or replaces a document. Returns false if it was unchanged (no write).
    @discardableResult
    public func upsert(_ doc: SearchDocument) throws -> Bool {
        guard let db else { return false }
        let fp = doc.fingerprint
        if let existing = try metaFingerprint(doc.id), existing == fp { return false }
        try Self.exec(db, "BEGIN IMMEDIATE;")
        do {
            try deleteRow(doc.id)
            try withStatement("INSERT INTO docs(id, kind, title, body, tags) VALUES(?,?,?,?,?);") { s in
                bind(s, 1, doc.id.uuidString); bind(s, 2, doc.kind.rawValue)
                bind(s, 3, doc.title); bind(s, 4, doc.body); bind(s, 5, doc.tags)
                try step(s)
            }
            let rowid = sqlite3_last_insert_rowid(db)
            try withStatement("INSERT INTO doc_meta(id, kind, fingerprint, parent_id, archived, rowid_ref) VALUES(?,?,?,?,?,?);") { s in
                bind(s, 1, doc.id.uuidString); bind(s, 2, doc.kind.rawValue); bind(s, 3, fp)
                bind(s, 4, doc.parentID?.uuidString); sqlite3_bind_int(s, 5, doc.isArchived ? 1 : 0)
                sqlite3_bind_int64(s, 6, rowid)
                try step(s)
            }
            try Self.exec(db, "COMMIT;")
            return true
        } catch {
            try? Self.exec(db, "ROLLBACK;")
            throw error
        }
    }

    public func upsert(_ docs: [SearchDocument]) throws -> Int {
        var changed = 0
        for d in docs where try upsert(d) { changed += 1 }
        return changed
    }

    public func remove(id: UUID) throws {
        guard let db else { return }
        try Self.exec(db, "BEGIN IMMEDIATE;")
        do { try deleteRow(id); try Self.exec(db, "COMMIT;") }
        catch { try? Self.exec(db, "ROLLBACK;"); throw error }
    }

    public func removeAll() throws {
        guard let db else { return }
        try Self.exec(db, "DELETE FROM docs; DELETE FROM doc_meta;")
    }

    /// Removes documents whose IDs are not in `liveIDs` (used after restore / consistency checks).
    @discardableResult
    public func prune(keeping liveIDs: Set<UUID>) throws -> Int {
        let stale = try allIDs().subtracting(liveIDs)
        for id in stale { try remove(id: id) }
        return stale.count
    }

    public func allIDs() throws -> Set<UUID> {
        var out = Set<UUID>()
        try withStatement("SELECT id FROM doc_meta;") { s in
            while sqlite3_step(s) == SQLITE_ROW {
                if let id = UUID(uuidString: String(cString: sqlite3_column_text(s, 0))) { out.insert(id) }
            }
        }
        return out
    }

    public func count() throws -> Int {
        guard let db else { return 0 }
        return try Self.scalarInt(db, "SELECT COUNT(*) FROM doc_meta;")
    }

    // MARK: Querying

    /// Builds a safe FTS5 MATCH expression: every token is quoted (so user input can't inject
    /// FTS syntax) and the last token is a prefix match for search-as-you-type.
    public static func matchExpression(for query: String) -> String? {
        let tokens = query
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .prefix(12)
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " ")
    }

    public func search(_ query: String, kinds: Set<SearchKind> = Set(SearchKind.allCases),
                       includeArchived: Bool = false, limit: Int = 50) throws -> [SearchHit] {
        guard let match = Self.matchExpression(for: query), !kinds.isEmpty else { return [] }
        let kindList = kinds.map { "'\($0.rawValue)'" }.joined(separator: ",")
        let sql = """
        SELECT d.id, d.kind, d.title,
               snippet(docs, 3, char(2), char(3), '…', 12),
               m.parent_id, m.archived,
               bm25(docs, 0, 0, 10.0, 1.0, 5.0) AS score
        FROM docs d JOIN doc_meta m ON m.rowid_ref = d.rowid
        WHERE docs MATCH ? AND m.kind IN (\(kindList)) \(includeArchived ? "" : "AND m.archived = 0")
        ORDER BY score LIMIT ?;
        """
        var hits: [SearchHit] = []
        try withStatement(sql) { s in
            bind(s, 1, match)
            sqlite3_bind_int(s, 2, Int32(limit))
            while sqlite3_step(s) == SQLITE_ROW {
                guard let id = UUID(uuidString: text(s, 0)), let kind = SearchKind(rawValue: text(s, 1)) else { continue }
                var snippet = text(s, 3)
                // If the match was only in the title, show the title highlighted instead.
                if !snippet.contains(SearchHit.highlightStart) { snippet = "" }
                hits.append(SearchHit(id: id, kind: kind, title: text(s, 2), snippet: snippet,
                                      parentID: sqlite3_column_type(s, 4) == SQLITE_NULL ? nil : UUID(uuidString: text(s, 4)),
                                      isArchived: sqlite3_column_int(s, 5) != 0,
                                      rank: sqlite3_column_double(s, 6)))
            }
        }
        return hits
    }

    // MARK: SQLite helpers

    private func metaFingerprint(_ id: UUID) throws -> String? {
        var fp: String?
        try withStatement("SELECT fingerprint FROM doc_meta WHERE id = ?;") { s in
            bind(s, 1, id.uuidString)
            if sqlite3_step(s) == SQLITE_ROW { fp = text(s, 0) }
        }
        return fp
    }

    private func deleteRow(_ id: UUID) throws {
        try withStatement("DELETE FROM docs WHERE rowid IN (SELECT rowid_ref FROM doc_meta WHERE id = ?);") { s in
            bind(s, 1, id.uuidString); try step(s)
        }
        try withStatement("DELETE FROM doc_meta WHERE id = ?;") { s in
            bind(s, 1, id.uuidString); try step(s)
        }
    }

    private func withStatement(_ sql: String, _ body: (OpaquePointer) throws -> Void) throws {
        guard let db else { return }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else {
            throw SearchIndexError.sqlite(code: rc, message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        try body(stmt)
    }

    private func step(_ s: OpaquePointer) throws {
        let rc = sqlite3_step(s)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw SearchIndexError.sqlite(code: rc, message: db.map { String(cString: sqlite3_errmsg($0)) } ?? "")
        }
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw SearchIndexError.sqlite(code: rc, message: msg)
        }
    }

    private static func scalarInt(_ db: OpaquePointer, _ sql: String) throws -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SearchIndexError.sqlite(code: sqlite3_errcode(db), message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }
}

private let SQLITE_TRANSIENT_PTR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private func bind(_ s: OpaquePointer, _ i: Int32, _ value: String?) {
    if let value { sqlite3_bind_text(s, i, value, -1, SQLITE_TRANSIENT_PTR) }
    else { sqlite3_bind_null(s, i) }
}

private func text(_ s: OpaquePointer, _ i: Int32) -> String {
    sqlite3_column_text(s, i).map { String(cString: $0) } ?? ""
}
