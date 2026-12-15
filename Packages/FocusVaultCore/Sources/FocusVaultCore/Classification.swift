import Foundation

/// The four Eisenhower quadrants. The urgent/important flags are canonical;
/// a quadrant is always derived from them (and setting a quadrant sets them).
public enum Quadrant: Int, CaseIterable, Codable, Sendable, Identifiable {
    case doFirst = 1      // Q1 urgent + important
    case schedule = 2     // Q2 not urgent + important
    case delegate = 3     // Q3 urgent + not important
    case eliminate = 4    // Q4 not urgent + not important

    public var id: Int { rawValue }

    public init(isUrgent: Bool, isImportant: Bool) {
        switch (isUrgent, isImportant) {
        case (true, true): self = .doFirst
        case (false, true): self = .schedule
        case (true, false): self = .delegate
        case (false, false): self = .eliminate
        }
    }

    public var isUrgent: Bool { self == .doFirst || self == .delegate }
    public var isImportant: Bool { self == .doFirst || self == .schedule }

    public var title: String {
        switch self {
        case .doFirst: "Do First"
        case .schedule: "Schedule"
        case .delegate: "Delegate"
        case .eliminate: "Eliminate"
        }
    }

    public var subtitle: String {
        switch self {
        case .doFirst: "Urgent & Important"
        case .schedule: "Not Urgent & Important"
        case .delegate: "Urgent & Not Important"
        case .eliminate: "Not Urgent & Not Important"
        }
    }

    public var shortLabel: String { "Q\(rawValue)" }

    public var systemImage: String {
        switch self {
        case .doFirst: "flame"
        case .schedule: "calendar"
        case .delegate: "person.2"
        case .eliminate: "trash.slash"
        }
    }
}

/// Classification state of a task. Unclassified tasks live in the Inbox and are never shown
/// in the matrix, so the matrix itself only ever has four quadrants.
public struct Classification: Equatable, Codable, Sendable {
    public var isClassified: Bool
    public var isUrgent: Bool
    public var isImportant: Bool

    public init(isClassified: Bool, isUrgent: Bool, isImportant: Bool) {
        self.isClassified = isClassified
        self.isUrgent = isUrgent
        self.isImportant = isImportant
    }

    public static let inbox = Classification(isClassified: false, isUrgent: false, isImportant: false)

    public init(quadrant: Quadrant) {
        self.init(isClassified: true, isUrgent: quadrant.isUrgent, isImportant: quadrant.isImportant)
    }

    /// `nil` when the task is still in the Inbox.
    public var quadrant: Quadrant? {
        isClassified ? Quadrant(isUrgent: isUrgent, isImportant: isImportant) : nil
    }

    /// Setting a flag on an Inbox task classifies it (the other flag keeps its current value).
    public func settingUrgent(_ value: Bool) -> Classification {
        Classification(isClassified: true, isUrgent: value, isImportant: isImportant)
    }

    public func settingImportant(_ value: Bool) -> Classification {
        Classification(isClassified: true, isUrgent: isUrgent, isImportant: value)
    }
}

/// Optional, user-enabled rule: a classified, open task due within `withinDays` days
/// becomes urgent. It only ever *raises* urgency, never clears a user choice, and never
/// classifies Inbox tasks. Off by default.
public struct UrgencyAutomationRule: Equatable, Codable, Sendable {
    public var isEnabled: Bool
    public var withinDays: Int

    public init(isEnabled: Bool = false, withinDays: Int = 2) {
        self.isEnabled = isEnabled
        self.withinDays = max(0, withinDays)
    }

    /// Returns the classification after applying the rule, or `nil` if nothing changes.
    public func apply(to classification: Classification, dueDate: Date?, isCompleted: Bool,
                      now: Date, calendar: Calendar) -> Classification? {
        guard isEnabled, classification.isClassified, !classification.isUrgent,
              !isCompleted, let dueDate else { return nil }
        let today = calendar.startOfDay(for: now)
        guard let limit = calendar.date(byAdding: .day, value: withinDays + 1, to: today) else { return nil }
        guard dueDate < limit else { return nil }
        return classification.settingUrgent(true)
    }

    public var explanation: String {
        isEnabled
            ? "Tasks due within \(withinDays) day\(withinDays == 1 ? "" : "s") (or overdue) are marked urgent. Urgency is never removed automatically."
            : "Due dates never change urgency. You decide what is urgent."
    }
}
