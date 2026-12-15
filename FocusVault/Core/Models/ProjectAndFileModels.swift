import Foundation
import SwiftData
import FocusVaultCore

@Model
final class Project {
    @Attribute(.unique) var id: UUID
    var name: String
    var details: String
    var icon: String
    var colorHex: String
    var isCompleted: Bool
    var sortKey: Double
    var startDate: Date?
    var targetDate: Date?
    var createdAt: Date
    var updatedAt: Date
    var archivedAt: Date?
    var trashedAt: Date?

    var tasks: [TaskItem] = []
    var pages: [Page] = []
    @Relationship(deleteRule: .cascade, inverse: \Milestone.project) var milestones: [Milestone] = []

    init(name: String, icon: String = "folder", colorHex: String = "#3D5A80", sortKey: Double = Ordering.step) {
        self.id = UUID(); self.name = name; self.details = ""; self.icon = icon; self.colorHex = colorHex
        self.isCompleted = false; self.sortKey = sortKey; self.createdAt = Date(); self.updatedAt = Date()
    }

    /// Root tasks that are live (not trashed). Archived tasks still count toward history.
    var liveTasks: [TaskItem] { tasks.filter { $0.parent == nil && $0.trashedAt == nil } }

    var progress: Double? {
        let t = liveTasks
        return completionFraction(done: t.filter(\.isCompleted).count, total: t.count)
    }

    var orderedMilestones: [Milestone] { milestones.sorted { ($0.dueDate ?? .distantFuture, $0.sortKey) < ($1.dueDate ?? .distantFuture, $1.sortKey) } }
}

@Model
final class Milestone {
    @Attribute(.unique) var id: UUID
    var title: String
    var dueDate: Date?
    var isDone: Bool
    var sortKey: Double
    var project: Project?

    init(title: String, dueDate: Date? = nil, sortKey: Double = Ordering.step) {
        self.id = UUID(); self.title = title; self.dueDate = dueDate; self.isDone = false; self.sortKey = sortKey
    }
}

enum AttachmentState: String, Codable {
    /// Row inserted before the file is in place. Rows left in this state after a crash are cleaned up on launch.
    case importing
    case ready
    /// The file is gone from disk (detected on launch); the row is kept so the user sees what was lost.
    case missing
}

enum TextExtractionState: String, Codable {
    case notApplicable, pending, extracted, noText, failed
}

/// An imported file stored in app-local storage. Binary lives at `relativePath` under the FocusVault root.
@Model
final class Attachment {
    @Attribute(.unique) var id: UUID
    var originalFilename: String
    var contentType: String      // UTType identifier
    var byteSize: Int64
    var sha256: String
    var relativePath: String
    var importedAt: Date
    var stateRaw: String
    var textStateRaw: String
    var pixelWidth: Int?
    var pixelHeight: Int?
    var pageCount: Int?
    var trashedAt: Date?

    init(id: UUID, originalFilename: String, contentType: String, byteSize: Int64, sha256: String, relativePath: String) {
        self.id = id
        self.originalFilename = originalFilename
        self.contentType = contentType
        self.byteSize = byteSize
        self.sha256 = sha256
        self.relativePath = relativePath
        self.importedAt = Date()
        self.stateRaw = AttachmentState.importing.rawValue
        self.textStateRaw = TextExtractionState.notApplicable.rawValue
    }

    var state: AttachmentState {
        get { AttachmentState(rawValue: stateRaw) ?? .missing }
        set { stateRaw = newValue.rawValue }
    }

    var textState: TextExtractionState {
        get { TextExtractionState(rawValue: textStateRaw) ?? .notApplicable }
        set { textStateRaw = newValue.rawValue }
    }
}

enum AttachmentOwnerKind: String, Codable, CaseIterable {
    case task, page, project
}

/// Ownership of an attachment. One attachment may be referenced by many owners; the binary is
/// only deleted when the last reference is removed *and* the trash is emptied.
@Model
final class AttachmentRef {
    @Attribute(.unique) var id: UUID
    var attachmentID: UUID
    var ownerKindRaw: String
    var ownerID: UUID
    /// Set when the reference comes from an image/file block inside a page.
    var blockID: UUID?
    var caption: String
    var createdAt: Date

    init(attachmentID: UUID, ownerKind: AttachmentOwnerKind, ownerID: UUID, blockID: UUID? = nil, caption: String = "") {
        self.id = UUID(); self.attachmentID = attachmentID; self.ownerKindRaw = ownerKind.rawValue
        self.ownerID = ownerID; self.blockID = blockID; self.caption = caption; self.createdAt = Date()
    }

    var ownerKind: AttachmentOwnerKind { AttachmentOwnerKind(rawValue: ownerKindRaw) ?? .task }
}

enum ActivityKind: String, Codable {
    case created, completed, reopened, edited, moved, linked, attached, archived, trashed, restored
}

/// Lightweight recent-activity log (used by project dashboards). Pruned to the latest 500 entries.
@Model
final class ActivityEvent {
    @Attribute(.unique) var id: UUID
    var date: Date
    var kindRaw: String
    var entityID: UUID
    var entityKindRaw: String
    var projectID: UUID?
    var summary: String

    init(kind: ActivityKind, entityID: UUID, entityKind: AttachmentOwnerKind, projectID: UUID?, summary: String) {
        self.id = UUID(); self.date = Date(); self.kindRaw = kind.rawValue; self.entityID = entityID
        self.entityKindRaw = entityKind.rawValue; self.projectID = projectID; self.summary = summary
    }

    var kind: ActivityKind { ActivityKind(rawValue: kindRaw) ?? .edited }
}
