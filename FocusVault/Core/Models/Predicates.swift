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
