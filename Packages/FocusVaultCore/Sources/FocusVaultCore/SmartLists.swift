import Foundation

/// Minimal read-only view of a task, used by pure list/sort logic.
public protocol TaskSnapshot {
    var title: String { get }
    var dueDate: Date? { get }
    var startDate: Date? { get }
    var isCompleted: Bool { get }
    var isClassified: Bool { get }
    var isArchived: Bool { get }
    var isTrashed: Bool { get }
    var priority: Int { get }
    var createdAt: Date { get }
    var updatedAt: Date { get }
    var sortKey: Double { get }
}

public enum SmartList: String, CaseIterable, Codable, Sendable, Identifiable {
    case inbox, today, upcoming, overdue, all, completed
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .inbox: "Inbox"
        case .today: "Today"
        case .upcoming: "Upcoming"
        case .overdue: "Overdue"
        case .all: "All Tasks"
        case .completed: "Completed"
        }
    }

    public var systemImage: String {
        switch self {
        case .inbox: "tray"
        case .today: "sun.max"
        case .upcoming: "calendar.badge.clock"
        case .overdue: "exclamationmark.circle"
        case .all: "list.bullet"
        case .completed: "checkmark.circle"
        }
    }

    /// Whether a task belongs in this list. Archived and trashed tasks are never in smart lists.
    /// Overdue: open, due before *now* (a due date without time counts from the end of that day,
    /// so the caller passes the day's end for date-only tasks via `effectiveDue`).
    public func contains(_ t: some TaskSnapshot, effectiveDue: Date?, now: Date, calendar: Calendar,
                         upcomingDays: Int = 7) -> Bool {
        guard !t.isArchived, !t.isTrashed else { return false }
        let startToday = calendar.startOfDay(for: now)
        let startTomorrow = calendar.date(byAdding: .day, value: 1, to: startToday)!
        switch self {
        case .inbox:
            return !t.isClassified && !t.isCompleted
        case .today:
            guard !t.isCompleted, let due = t.dueDate else { return false }
            return due < startTomorrow   // due today, or overdue (shown in its own section)
        case .upcoming:
            guard !t.isCompleted, let due = t.dueDate else { return false }
            let limit = calendar.date(byAdding: .day, value: upcomingDays, to: startTomorrow)!
            return due >= startTomorrow && due < limit
        case .overdue:
            guard !t.isCompleted, let due = effectiveDue else { return false }
            return due < now
        case .all:
            return !t.isCompleted
        case .completed:
            return t.isCompleted
        }
    }
}

/// End of the effective due moment: a date-only due date is due until the end of that day.
public func effectiveDueDate(_ due: Date?, hasTime: Bool, calendar: Calendar) -> Date? {
    guard let due else { return nil }
    if hasTime { return due }
    return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: due))
}

public enum TaskSort: String, CaseIterable, Codable, Sendable, Identifiable {
    case manual, dueDate, created, priority, alphabetical, modified
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .manual: "Manual"
        case .dueDate: "Due Date"
        case .created: "Date Created"
        case .priority: "Priority"
        case .alphabetical: "Title"
        case .modified: "Last Modified"
        }
    }

    /// `true` if `a` should come before `b`. Ties fall back to manual order, then creation.
    public func areInIncreasingOrder(_ a: some TaskSnapshot, _ b: some TaskSnapshot) -> Bool {
        func tiebreak() -> Bool {
            a.sortKey != b.sortKey ? a.sortKey < b.sortKey : a.createdAt < b.createdAt
        }
        switch self {
        case .manual:
            return tiebreak()
        case .dueDate:
            switch (a.dueDate, b.dueDate) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true      // undated last
            case (nil, _?): return false
            default: return tiebreak()
            }
        case .created:
            return a.createdAt != b.createdAt ? a.createdAt > b.createdAt : tiebreak()
        case .priority:
            return a.priority != b.priority ? a.priority > b.priority : tiebreak()
        case .alphabetical:
            let r = a.title.localizedStandardCompare(b.title)
            return r == .orderedSame ? tiebreak() : r == .orderedAscending
        case .modified:
            return a.updatedAt != b.updatedAt ? a.updatedAt > b.updatedAt : tiebreak()
        }
    }
}

/// Progress for a parent task or project. Returns 0…1, or nil when there is nothing to count.
public func completionFraction(done: Int, total: Int) -> Double? {
    total > 0 ? Double(done) / Double(total) : nil
}
