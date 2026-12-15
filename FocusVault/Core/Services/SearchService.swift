import Foundation
import SwiftData
import FocusVaultCore

/// Bridges SwiftData records to the FTS5 `SearchIndex`.
///
/// - Incremental: every save path calls `index(_:)` for the changed record. Documents are built
///   on the main actor (cheap: strings only) and written by the index actor off the main thread.
///   Unchanged documents are skipped via a content fingerprint.
/// - Consistent: `rebuild(context:)` re-indexes everything and prunes IDs that no longer exist.
///   It runs on first launch, after a backup restore, and whenever the index schema changes.
/// - Derived: the index file is excluded from device backups and from `.focusvaultbackup`.
@MainActor
@Observable
final class SearchService {
    private let searchIndex: SearchIndex?
    private(set) var isRebuilding = false
    private(set) var lastError: String?

    init(index: SearchIndex?) { self.searchIndex = index }

    // MARK: Indexing

    func index(_ task: TaskItem) {
        let root = rootTask(task)
        guard task.parent == nil else {
            // Subtasks are searchable as part of their root task.
            index(root); return
        }
        let subText = TaskService.flattenSubtasks(root).map { $0.title + " " + $0.notes }.joined(separator: "\n")
        let checklist = root.checklist.map(\.text).joined(separator: "\n")
        let doc = SearchDocument(id: root.id, kind: .task, title: root.title,
                                 body: [root.details, root.notes, subText, checklist].filter { !$0.isEmpty }.joined(separator: "\n"),
                                 tags: root.tags.map(\.name).joined(separator: " ") + " " + (root.project?.name ?? ""),
                                 parentID: root.project?.id,
                                 isArchived: root.archivedAt != nil || root.trashedAt != nil)
        write([doc])
    }

    func index(_ page: Page) {
        let body = BlockDocument.plainText(page.orderedBlocks.map(\.block))
        let doc = SearchDocument(id: page.id, kind: .page, title: page.displayTitle, body: body,
                                 tags: page.tags.map(\.name).joined(separator: " "),
                                 parentID: page.parentPage?.id,
                                 isArchived: page.archivedAt != nil || page.trashedAt != nil)
        write([doc])
    }

    func index(_ project: Project) {
        let doc = SearchDocument(id: project.id, kind: .project, title: project.name, body: project.details,
                                 isArchived: project.archivedAt != nil || project.trashedAt != nil)
        write([doc])
    }

    /// `extractedText` is PDF/plain text pulled off the main thread by the attachment service.
    func index(_ attachment: Attachment, extractedText: String? = nil, ownerID: UUID? = nil) {
        let doc = SearchDocument(id: attachment.id, kind: .attachment, title: attachment.originalFilename,
                                 body: extractedText ?? "", parentID: ownerID,
                                 isArchived: attachment.trashedAt != nil)
        write([doc])
    }

    func remove(id: UUID) {
        guard let index = searchIndex else { return }
        Task { do { try await index.remove(id: id) } catch { self.lastError = error.localizedDescription } }
    }

    private func write(_ docs: [SearchDocument]) {
        guard let index = searchIndex else { return }
        Task {
            do { _ = try await index.upsert(docs) }
            catch { self.lastError = error.localizedDescription }
        }
    }

    private func rootTask(_ t: TaskItem) -> TaskItem {
        var cur = t
        while let p = cur.parent { cur = p }
        return cur
    }

    /// Full rebuild in batches, yielding between batches so the UI stays responsive.
    func rebuild(context: ModelContext) async {
        guard let store = searchIndex, !isRebuilding else { return }
        isRebuilding = true
        defer { isRebuilding = false }
        var live = Set<UUID>()
        let tasks = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.parent == nil }))) ?? []
        for (i, t) in tasks.enumerated() {
            self.index(t); live.insert(t.id)
            if i % 200 == 199 { await Task.yield() }
        }
        let pages = (try? context.fetch(FetchDescriptor<Page>())) ?? []
        for (i, p) in pages.enumerated() {
            self.index(p); live.insert(p.id)
            if i % 50 == 49 { await Task.yield() }
        }
        for p in (try? context.fetch(FetchDescriptor<Project>())) ?? [] { self.index(p); live.insert(p.id) }
        // Attachments keep their previously extracted text unless re-extracted; only filenames are refreshed here.
        for a in (try? context.fetch(FetchDescriptor<Attachment>())) ?? [] { live.insert(a.id) }
        do { _ = try await store.prune(keeping: live) } catch { lastError = error.localizedDescription }
    }

    // MARK: Querying

    func search(_ query: String, kinds: Set<SearchKind>, includeArchived: Bool) async -> [SearchHit] {
        guard let index = searchIndex else { return [] }
        do { return try await index.search(query, kinds: kinds, includeArchived: includeArchived, limit: 100) }
        catch { lastError = error.localizedDescription; return [] }
    }
}

extension TaskService {
    static func flattenSubtasks(_ t: TaskItem) -> [TaskItem] {
        t.subtasks.flatMap { [$0] + flattenSubtasks($0) }
    }
}

/// Persisted recent queries (most recent first, max 10).
struct RecentSearches {
    private static let key = "FocusVault.RecentSearches"
    static func load() -> [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        var list = load().filter { $0.caseInsensitiveCompare(t) != .orderedSame }
        list.insert(t, at: 0)
        UserDefaults.standard.set(Array(list.prefix(10)), forKey: key)
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
