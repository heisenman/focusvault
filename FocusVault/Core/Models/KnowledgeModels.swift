import Foundation
import SwiftData
import FocusVaultCore

/// Top-level container in the knowledge base (Workspace = the whole app; it has Spaces).
@Model
final class Space {
    @Attribute(.unique) var id: UUID
    var name: String
    var icon: String          // SF Symbol name
    var colorHex: String
    var sortKey: Double
    var createdAt: Date
    var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \Folder.space) var folders: [Folder] = []
    @Relationship(deleteRule: .cascade, inverse: \Page.space) var pages: [Page] = []

    init(name: String, icon: String = "square.stack.3d.up", colorHex: String = "#3D5A80", sortKey: Double = Ordering.step) {
        self.id = UUID(); self.name = name; self.icon = icon; self.colorHex = colorHex
        self.sortKey = sortKey; self.createdAt = Date(); self.updatedAt = Date()
    }

    var rootFolders: [Folder] { folders.filter { $0.parentFolder == nil }.sorted { $0.sortKey < $1.sortKey } }
    /// Pages placed directly in the space (not in a folder, not nested under another page).
    var rootPages: [Page] {
        pages.filter { $0.folder == nil && $0.parentPage == nil && $0.trashedAt == nil && $0.archivedAt == nil }
            .sorted { $0.sortKey < $1.sortKey }
    }
}

@Model
final class Folder {
    @Attribute(.unique) var id: UUID
    var name: String
    var sortKey: Double
    var createdAt: Date
    var updatedAt: Date
    var space: Space?
    var parentFolder: Folder?
    @Relationship(deleteRule: .cascade, inverse: \Folder.parentFolder) var subfolders: [Folder] = []
    @Relationship(deleteRule: .cascade, inverse: \Page.folder) var pages: [Page] = []

    init(name: String, space: Space?, parentFolder: Folder? = nil, sortKey: Double = Ordering.step) {
        self.id = UUID(); self.name = name; self.space = space; self.parentFolder = parentFolder
        self.sortKey = sortKey; self.createdAt = Date(); self.updatedAt = Date()
    }

    var orderedSubfolders: [Folder] { subfolders.sorted { $0.sortKey < $1.sortKey } }
    var rootPages: [Page] {
        pages.filter { $0.parentPage == nil && $0.trashedAt == nil && $0.archivedAt == nil }.sorted { $0.sortKey < $1.sortKey }
    }
}

/// A knowledge page. Content is stored as ordered `DocumentBlock`s, loaded only when the page opens.
@Model
final class Page {
    @Attribute(.unique) var id: UUID
    var title: String
    var icon: String?             // emoji or SF Symbol name
    var coverAttachmentID: UUID?
    var isFavorite: Bool
    var isPinned: Bool
    var sortKey: Double
    /// First ~240 characters of body text, kept in sync on save, for list rows (avoids loading blocks).
    var preview: String
    var createdAt: Date
    var updatedAt: Date
    var lastOpenedAt: Date?
    var archivedAt: Date?
    var trashedAt: Date?

    var space: Space?
    var folder: Folder?
    var parentPage: Page?
    @Relationship(deleteRule: .cascade, inverse: \Page.parentPage) var children: [Page] = []
    @Relationship(deleteRule: .cascade, inverse: \DocumentBlock.page) var blocks: [DocumentBlock] = []
    @Relationship(deleteRule: .cascade, inverse: \PageLink.sourcePage) var outgoingLinks: [PageLink] = []
    @Relationship(deleteRule: .cascade, inverse: \TaskPageLink.page) var taskLinks: [TaskPageLink] = []
    @Relationship(deleteRule: .nullify, inverse: \Project.pages) var project: Project?
    @Relationship(deleteRule: .nullify, inverse: \Tag.pages) var tags: [Tag] = []

    init(title: String, space: Space?, folder: Folder? = nil, parentPage: Page? = nil, sortKey: Double = Ordering.step) {
        self.id = UUID(); self.title = title; self.space = space; self.folder = folder; self.parentPage = parentPage
        self.isFavorite = false; self.isPinned = false; self.sortKey = sortKey; self.preview = ""
        self.createdAt = Date(); self.updatedAt = Date()
    }

    var orderedBlocks: [DocumentBlock] { blocks.sorted { $0.sortKey < $1.sortKey } }
    var visibleChildren: [Page] {
        children.filter { $0.trashedAt == nil && $0.archivedAt == nil }.sorted { $0.sortKey < $1.sortKey }
    }
    var displayTitle: String { title.isEmpty ? "Untitled" : title }

    /// Root-to-self chain for breadcrumbs: Space › Folder… › Page… › self.
    var breadcrumb: [String] {
        var trail: [String] = []
        var p: Page? = parentPage
        while let cur = p { trail.insert(cur.displayTitle, at: 0); p = cur.parentPage }
        var f: Folder? = (parentPage?.rootAncestor ?? self).folder
        while let cur = f { trail.insert(cur.name, at: 0); f = cur.parentFolder }
        if let s = (parentPage?.rootAncestor ?? self).space { trail.insert(s.name, at: 0) }
        return trail
    }

    var rootAncestor: Page {
        var p = self
        while let parent = p.parentPage { p = parent }
        return p
    }

    var linkState: LinkTargetState {
        if trashedAt != nil { return .trashed }
        if archivedAt != nil { return .archived }
        return .available
    }
}

/// One block of page content. `payload` is JSON-encoded `FocusVaultCore.BlockContent`.
@Model
final class DocumentBlock {
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var indent: Int
    var sortKey: Double
    var payload: Data
    var page: Page?

    init(block: Block, sortKey: Double) {
        self.id = block.id
        self.kindRaw = block.kind.rawValue
        self.indent = block.indent
        self.sortKey = sortKey
        self.payload = (try? JSONEncoder().encode(block.content)) ?? Data()
    }

    var block: Block {
        get {
            Block(id: id, kind: BlockKind(rawValue: kindRaw) ?? .paragraph, indent: indent,
                  content: (try? JSONDecoder().decode(BlockContent.self, from: payload)) ?? BlockContent())
        }
        set {
            kindRaw = newValue.kind.rawValue
            indent = newValue.indent
            payload = (try? JSONEncoder().encode(newValue.content)) ?? payload
        }
    }
}

/// Page → page link, derived from inline links in the source page's blocks.
/// The target is stored by ID (not a relationship) so a deleted target becomes a visible
/// "missing" link rather than silently disappearing. Backlinks = links where targetPageID == page.id.
@Model
final class PageLink {
    @Attribute(.unique) var id: UUID
    var targetPageID: UUID
    var createdAt: Date
    var sourcePage: Page?

    init(source: Page, targetPageID: UUID) {
        self.id = UUID(); self.sourcePage = source; self.targetPageID = targetPageID; self.createdAt = Date()
    }
}

/// Many-to-many task ↔ page link. `blockID` is set when the link was created from (or is shown as)
/// a task-reference block, so the page can show where the task is embedded.
@Model
final class TaskPageLink {
    @Attribute(.unique) var id: UUID
    var blockID: UUID?
    var createdAt: Date
    var task: TaskItem?
    var page: Page?

    init(task: TaskItem, page: Page, blockID: UUID? = nil) {
        self.id = UUID(); self.task = task; self.page = page; self.blockID = blockID; self.createdAt = Date()
    }
}
