import Foundation
import SwiftData

/// Shared predicates, declared with explicit types. Inline `@Query(filter: #Predicate { … })` with
/// several optional comparisons is too slow for the Swift type checker.
enum TaskPredicates {
    /// Root tasks that are not archived or trashed (any classification, any completion).
    static let liveRoots: Predicate<TaskItem> = #Predicate<TaskItem> { (t: TaskItem) -> Bool in
        t.parent == nil && t.trashedAt == nil && t.archivedAt == nil
    }

    /// Live root tasks that have a due date.
    static let liveRootsWithDueDate: Predicate<TaskItem> = #Predicate<TaskItem> { (t: TaskItem) -> Bool in
        t.parent == nil && t.trashedAt == nil && t.archivedAt == nil && t.dueDate != nil
    }
}

extension TaskPredicates {
    /// Root tasks regardless of archive/trash state.
    static let allRoots: Predicate<TaskItem> = #Predicate<TaskItem> { (t: TaskItem) -> Bool in
        t.parent == nil
    }

    /// Live root tasks in one quadrant (completed included).
    static func quadrant(urgent: Bool, important: Bool) -> Predicate<TaskItem> {
        #Predicate<TaskItem> { (t: TaskItem) -> Bool in
            t.isClassified == true && t.isUrgent == urgent && t.isImportant == important &&
                t.parent == nil && t.trashedAt == nil && t.archivedAt == nil
        }
    }

    /// Open, unclassified live root tasks.
    static let inbox: Predicate<TaskItem> = #Predicate<TaskItem> { (t: TaskItem) -> Bool in
        t.isClassified == false && t.isCompleted == false &&
            t.parent == nil && t.trashedAt == nil && t.archivedAt == nil
    }

    static func id(_ id: UUID) -> Predicate<TaskItem> {
        #Predicate<TaskItem> { (t: TaskItem) -> Bool in t.id == id }
    }

    static func occurrenceKey(_ key: String) -> Predicate<TaskItem> {
        let optionalKey: String? = key
        return #Predicate<TaskItem> { (t: TaskItem) -> Bool in t.occurrenceKey == optionalKey }
    }

    /// Candidates for the urgency automation rule.
    static let urgencyCandidates: Predicate<TaskItem> = #Predicate<TaskItem> { (t: TaskItem) -> Bool in
        t.isClassified == true && t.isUrgent == false && t.isCompleted == false &&
            t.trashedAt == nil && t.dueDate != nil
    }
}

enum ProjectPredicates {
    static let active: Predicate<Project> = #Predicate<Project> { (p: Project) -> Bool in
        p.trashedAt == nil && p.archivedAt == nil
    }
    static let notTrashed: Predicate<Project> = #Predicate<Project> { (p: Project) -> Bool in
        p.trashedAt == nil
    }
    static let trashed: Predicate<Project> = #Predicate<Project> { (p: Project) -> Bool in
        p.trashedAt != nil
    }
    static func id(_ id: UUID) -> Predicate<Project> {
        #Predicate<Project> { (p: Project) -> Bool in p.id == id }
    }
}

enum MiscPredicates {
    static func attachmentRefs(owner id: UUID) -> Predicate<AttachmentRef> {
        #Predicate<AttachmentRef> { (r: AttachmentRef) -> Bool in r.ownerID == id }
    }
    static func activity(project id: UUID) -> Predicate<ActivityEvent> {
        let optionalID: UUID? = id
        return #Predicate<ActivityEvent> { (e: ActivityEvent) -> Bool in e.projectID == optionalID }
    }
}
