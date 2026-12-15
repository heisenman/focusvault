import Foundation

/// A reminder that should be delivered at `fireDate`.
public struct PlannedReminder: Equatable, Hashable, Sendable {
    public let identifier: String   // stable: "<reminderID>" or "<reminderID>|<occurrenceKey>"
    public let taskID: UUID
    public let fireDate: Date

    public init(identifier: String, taskID: UUID, fireDate: Date) {
        self.identifier = identifier
        self.taskID = taskID
        self.fireDate = fireDate
    }
}

public enum ReminderTrigger: Equatable, Codable, Sendable {
    case absolute(Date)
    /// Minutes before the effective due date (0 = at due time).
    case beforeDue(minutes: Int)

    public func fireDate(due: Date?) -> Date? {
        switch self {
        case .absolute(let d): return d
        case .beforeDue(let m): return due.map { $0.addingTimeInterval(TimeInterval(-m * 60)) }
        }
    }
}

/// Diff between what iOS currently has pending and what should be pending.
public struct ReminderSchedulePlan: Equatable, Sendable {
    public var toAdd: [PlannedReminder]
    public var toRemove: [String]
    /// Reminders that are wanted but did not fit under the system limit. They are scheduled
    /// later, when earlier ones have fired and the app next refreshes (launch / foreground / edit).
    public var deferred: [PlannedReminder]
}

public enum ReminderPlanner {
    /// iOS keeps at most 64 pending local notifications per app (the soonest are kept).
    /// We keep a little headroom.
    public static let systemLimit = 64
    public static let budget = 60

    /// Picks the soonest future reminders within the budget and diffs against pending IDs.
    public static func plan(desired: [PlannedReminder], pendingIdentifiers: Set<String>,
                            now: Date, budget: Int = budget) -> ReminderSchedulePlan {
        let future = desired
            .filter { $0.fireDate > now }
            .sorted { $0.fireDate != $1.fireDate ? $0.fireDate < $1.fireDate : $0.identifier < $1.identifier }
        // Dedupe by identifier (keep the soonest).
        var seen = Set<String>()
        let unique = future.filter { seen.insert($0.identifier).inserted }
        let kept = Array(unique.prefix(budget))
        let deferred = Array(unique.dropFirst(budget))
        let keptIDs = Set(kept.map(\.identifier))
        return ReminderSchedulePlan(
            toAdd: kept.filter { !pendingIdentifiers.contains($0.identifier) },
            toRemove: pendingIdentifiers.subtracting(keptIDs).sorted(),
            deferred: deferred
        )
    }
}

/// How much of a task is revealed in a notification (user setting).
public enum NotificationPrivacy: String, CaseIterable, Codable, Sendable, Identifiable {
    case full, titleOnly, hidden
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .full: "Title and Details"
        case .titleOnly: "Title Only"
        case .hidden: "Hide Content"
        }
    }

    public func content(title: String, details: String?) -> (title: String, body: String) {
        switch self {
        case .full: return (title, details ?? "")
        case .titleOnly: return (title, "")
        case .hidden: return ("FocusVault", "You have a task reminder.")
        }
    }
}
