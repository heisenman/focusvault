import Foundation
import SwiftData
import FocusVaultCore

/// A task. Subtasks are `TaskItem`s with a `parent` (they get completion, notes, due dates and
/// ordering for free and can nest). Only root tasks (`parent == nil`) appear in the matrix and
/// smart lists; subtasks appear inside their parent.
@Model
final class TaskItem {
    @Attribute(.unique) var id: UUID
    var title: String
    var details: String
    var notes: String

    // Classification — the urgent/important flags are canonical. See FocusVaultCore.Classification.
    var isClassified: Bool
    var isUrgent: Bool
    var isImportant: Bool
    /// When the urgency automation rule last raised urgency (nil if the user set it).
    var urgencyAutoSetAt: Date?

    var priority: Int
    var isCompleted: Bool
    var startDate: Date?
    var dueDate: Date?
    var hasDueTime: Bool
    var estimatedMinutes: Int?
    var actualMinutes: Int?

    /// Manual order within the task's current quadrant / list.
    var sortKey: Double

    // Recurrence
    var recurrenceData: Data?
    var seriesID: UUID?
    var seriesAnchor: Date?
    var occurrenceIndex: Int
    /// "<seriesID>|yyyy-MM-dd" — deduplicates generated occurrences.
    var occurrenceKey: String?

    var createdAt: Date
    var updatedAt: Date
    var completedAt: Date?
    var archivedAt: Date?
    var trashedAt: Date?

    @Relationship(deleteRule: .nullify, inverse: \Project.tasks) var project: Project?
    @Relationship(deleteRule: .nullify, inverse: \Tag.tasks) var tags: [Tag] = []
    @Relationship(deleteRule: .cascade, inverse: \TaskItem.parent) var subtasks: [TaskItem] = []
    var parent: TaskItem?
    @Relationship(deleteRule: .cascade, inverse: \ChecklistItem.task) var checklist: [ChecklistItem] = []
    @Relationship(deleteRule: .cascade, inverse: \ReminderItem.task) var reminders: [ReminderItem] = []
    @Relationship(deleteRule: .cascade, inverse: \TaskPageLink.task) var pageLinks: [TaskPageLink] = []

    init(id: UUID = UUID(), title: String, details: String = "", classification: Classification = .inbox,
         priority: Int = 0, dueDate: Date? = nil, hasDueTime: Bool = false, sortKey: Double = Ordering.step) {
        let now = Date()
        self.id = id
        self.title = title
        self.details = details
        self.notes = ""
        self.isClassified = classification.isClassified
        self.isUrgent = classification.isUrgent
        self.isImportant = classification.isImportant
        self.priority = priority
        self.isCompleted = false
        self.dueDate = dueDate
        self.hasDueTime = hasDueTime
        self.sortKey = sortKey
        self.occurrenceIndex = 1
        self.createdAt = now
        self.updatedAt = now
    }

    // MARK: Derived

    var classification: Classification {
        get { Classification(isClassified: isClassified, isUrgent: isUrgent, isImportant: isImportant) }
        set {
            isClassified = newValue.isClassified
            isUrgent = newValue.isUrgent
            isImportant = newValue.isImportant
            touch()
        }
    }

    var quadrant: Quadrant? { classification.quadrant }

    var recurrence: RecurrenceRule? {
        get { recurrenceData.flatMap { try? JSONDecoder().decode(RecurrenceRule.self, from: $0) } }
        set { recurrenceData = newValue.flatMap { try? JSONEncoder().encode($0) }; touch() }
    }

    var isTrashed: Bool { trashedAt != nil }
    var isArchived: Bool { archivedAt != nil }

    var orderedSubtasks: [TaskItem] {
        subtasks.filter { $0.trashedAt == nil }.sorted { $0.sortKey < $1.sortKey }
    }

    var orderedChecklist: [ChecklistItem] { checklist.sorted { $0.sortKey < $1.sortKey } }

    /// Progress across subtasks and checklist items, or nil if there are none.
    var progress: Double? {
        let subs = orderedSubtasks
        let items = checklist
        let total = subs.count + items.count
        let done = subs.filter(\.isCompleted).count + items.filter(\.isDone).count
        return completionFraction(done: done, total: total)
    }

    var effectiveDue: Date? { effectiveDueDate(dueDate, hasTime: hasDueTime, calendar: .current) }

    var isOverdue: Bool {
        guard !isCompleted, let due = effectiveDue else { return false }
        return due < .now
    }

    func touch() { updatedAt = Date() }
}

extension TaskItem: TaskSnapshot {}

@Model
final class ChecklistItem {
    @Attribute(.unique) var id: UUID
    var text: String
    var isDone: Bool
    var sortKey: Double
    var task: TaskItem?

    init(text: String, sortKey: Double) {
        self.id = UUID()
        self.text = text
        self.isDone = false
        self.sortKey = sortKey
    }
}

/// A local reminder for a task. `notificationID` is the stable UNNotificationRequest identifier.
@Model
final class ReminderItem {
    @Attribute(.unique) var id: UUID
    /// Absolute date (if `minutesBeforeDue` is nil).
    var date: Date?
    /// Relative to the task's effective due date (0 = at due time).
    var minutesBeforeDue: Int?
    var createdAt: Date
    var task: TaskItem?

    init(date: Date) {
        self.id = UUID(); self.date = date; self.createdAt = Date()
    }

    init(minutesBeforeDue: Int) {
        self.id = UUID(); self.minutesBeforeDue = minutesBeforeDue; self.createdAt = Date()
    }

    var trigger: ReminderTrigger? {
        if let minutesBeforeDue { return .beforeDue(minutes: minutesBeforeDue) }
        if let date { return .absolute(date) }
        return nil
    }

    var notificationID: String { "reminder-\(id.uuidString)" }

    var label: String {
        if let m = minutesBeforeDue {
            switch m {
            case 0: return "At due time"
            case ..<60: return "\(m) min before"
            case 60..<1440 where m % 60 == 0: return "\(m / 60) hr before"
            case 1440...: return m % 1440 == 0 ? "\(m / 1440) day\(m == 1440 ? "" : "s") before" : "\(m) min before"
            default: return "\(m) min before"
            }
        }
        return date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Reminder"
    }
}

@Model
final class Tag {
    @Attribute(.unique) var id: UUID
    /// Unique, compared case-insensitively by `TagService`.
    var name: String
    var colorHex: String
    var createdAt: Date
    var tasks: [TaskItem] = []
    var pages: [Page] = []

    init(name: String, colorHex: String = "#6B7785") {
        self.id = UUID(); self.name = name; self.colorHex = colorHex; self.createdAt = Date()
    }
}
