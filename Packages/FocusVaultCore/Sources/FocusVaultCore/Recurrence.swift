import Foundation

/// Weekday using `Calendar` numbering (1 = Sunday … 7 = Saturday).
public enum Weekday: Int, CaseIterable, Codable, Sendable, Comparable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday
    public static func < (l: Weekday, r: Weekday) -> Bool { l.rawValue < r.rawValue }
    public static let workdays: Set<Weekday> = [.monday, .tuesday, .wednesday, .thursday, .friday]
    public var shortName: String {
        ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][rawValue - 1]
    }
}

public enum RecurrenceFrequency: String, CaseIterable, Codable, Sendable {
    case daily, weekly, monthly, yearly
}

public enum RecurrenceEnd: Equatable, Codable, Sendable {
    case never
    case afterOccurrences(Int)
    case onDate(Date)
}

/// What happens when the app finds occurrences that passed without being completed.
public enum MissedOccurrencePolicy: String, Codable, Sendable, CaseIterable {
    /// The open occurrence stays (shown as overdue). Completing it jumps to the next
    /// occurrence after *now*, skipping missed dates. Default.
    case skipToNext
    /// Completing advances one step at a time, even if that date is also in the past.
    case catchUp
}

/// A recurrence rule. Dates are computed in `timeZoneIdentifier`, so a task that repeats
/// at 09:00 stays at 09:00 wall-clock time across daylight-saving changes.
public struct RecurrenceRule: Equatable, Codable, Sendable {
    public var frequency: RecurrenceFrequency
    /// Repeat every `interval` units (≥ 1).
    public var interval: Int
    /// For weekly rules: which weekdays. Empty means "the weekday of the anchor date".
    public var weekdays: Set<Weekday>
    public var end: RecurrenceEnd
    public var timeZoneIdentifier: String
    public var missedPolicy: MissedOccurrencePolicy

    public init(frequency: RecurrenceFrequency, interval: Int = 1, weekdays: Set<Weekday> = [],
                end: RecurrenceEnd = .never, timeZone: TimeZone = .current,
                missedPolicy: MissedOccurrencePolicy = .skipToNext) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.weekdays = weekdays
        self.end = end
        self.timeZoneIdentifier = timeZone.identifier
        self.missedPolicy = missedPolicy
    }

    public static func daily(timeZone: TimeZone = .current) -> RecurrenceRule {
        .init(frequency: .daily, timeZone: timeZone)
    }
    public static func weekdaysOnly(timeZone: TimeZone = .current) -> RecurrenceRule {
        .init(frequency: .weekly, weekdays: Weekday.workdays, timeZone: timeZone)
    }

    public var timeZone: TimeZone { TimeZone(identifier: timeZoneIdentifier) ?? .current }

    public var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return cal
    }

    public var summary: String {
        let unit: String
        switch frequency {
        case .daily: unit = interval == 1 ? "day" : "\(interval) days"
        case .weekly: unit = interval == 1 ? "week" : "\(interval) weeks"
        case .monthly: unit = interval == 1 ? "month" : "\(interval) months"
        case .yearly: unit = interval == 1 ? "year" : "\(interval) years"
        }
        var text = "Every \(unit)"
        if frequency == .weekly, !weekdays.isEmpty {
            if weekdays == Weekday.workdays, interval == 1 { text = "Every weekday" }
            else { text += " on " + weekdays.sorted().map(\.shortName).joined(separator: ", ") }
        }
        switch end {
        case .never: break
        case .afterOccurrences(let n): text += ", \(n) times"
        case .onDate(let d):
            let f = DateFormatter(); f.dateStyle = .medium; f.timeZone = timeZone
            text += ", until \(f.string(from: d))"
        }
        return text
    }
}

public enum RecurrenceEngine {
    /// Stable identity for one occurrence: series + local calendar day in the rule's zone.
    /// Used to deduplicate generated tasks across restarts, double taps and restores.
    public static func occurrenceKey(seriesID: UUID, date: Date, rule: RecurrenceRule) -> String {
        let c = rule.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%@|%04d-%02d-%02d", seriesID.uuidString, c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The next occurrence strictly after `date`, ignoring end conditions.
    /// `anchor` is the series' first date (keeps day-of-month for monthly rules: Jan 31 → Feb 28/29 → Mar 31).
    public static func nextRaw(after date: Date, anchor: Date, rule: RecurrenceRule) -> Date? {
        let cal = rule.calendar
        let time = cal.dateComponents([.hour, .minute, .second], from: anchor)
        switch rule.frequency {
        case .daily:
            return cal.date(byAdding: .day, value: rule.interval, to: date).map { settingTime($0, time, cal) }
        case .weekly:
            let days = rule.weekdays.isEmpty
                ? [Weekday(rawValue: cal.component(.weekday, from: anchor))!]
                : rule.weekdays.sorted()
            // Work week-by-week from the start of the anchor's week so `interval` is respected.
            let anchorWeek = startOfWeek(anchor, cal)
            var candidateDay = cal.startOfDay(for: date)
            for _ in 0..<(7 * rule.interval * 2 + 7) {
                guard let next = cal.date(byAdding: .day, value: 1, to: candidateDay) else { return nil }
                candidateDay = next
                let wd = Weekday(rawValue: cal.component(.weekday, from: candidateDay))!
                guard days.contains(wd) else { continue }
                let weeks = cal.dateComponents([.weekOfYear], from: anchorWeek, to: startOfWeek(candidateDay, cal)).weekOfYear ?? 0
                guard weeks % rule.interval == 0 else { continue }
                let result = settingTime(candidateDay, time, cal)
                if result > date { return result }
            }
            return nil
        case .monthly, .yearly:
            let unit: Calendar.Component = rule.frequency == .monthly ? .month : .year
            // Count steps from the anchor so day-of-month clamping never drifts.
            var step = 1
            while step < 100_000 {
                guard let d = cal.date(byAdding: unit, value: step * rule.interval, to: anchor) else { return nil }
                if d > date { return d }
                step += 1
            }
            return nil
        }
    }

    /// The next occurrence after `current` honoring end conditions.
    /// `completedCount` is how many occurrences of the series exist up to and including `current`.
    public static func next(after current: Date, anchor: Date, rule: RecurrenceRule,
                            completedCount: Int, now: Date) -> Date? {
        var candidate = nextRaw(after: current, anchor: anchor, rule: rule)
        var count = completedCount
        if rule.missedPolicy == .skipToNext {
            // Skip missed dates: advance until the candidate is after now.
            var guardCounter = 0
            while let c = candidate, c <= now, guardCounter < 10_000 {
                candidate = nextRaw(after: c, anchor: anchor, rule: rule)
                count += 1
                guardCounter += 1
            }
        }
        guard let result = candidate else { return nil }
        switch rule.end {
        case .never: return result
        case .afterOccurrences(let n): return count < n ? result : nil
        case .onDate(let end):
            let endOfDay = rule.calendar.date(byAdding: .day, value: 1, to: rule.calendar.startOfDay(for: end)) ?? end
            return result < endOfDay ? result : nil
        }
    }

    /// Occurrence dates within `[start, end)`, for calendar previews. Limited to `limit` items.
    public static func occurrences(anchor: Date, rule: RecurrenceRule, in range: Range<Date>, limit: Int = 500) -> [Date] {
        var out: [Date] = []
        var current: Date? = anchor
        var index = 1
        while let c = current, c < range.upperBound, out.count < limit {
            if case .afterOccurrences(let n) = rule.end, index > n { break }
            if case .onDate(let end) = rule.end, c > rule.calendar.date(byAdding: .day, value: 1, to: rule.calendar.startOfDay(for: end))! { break }
            if c >= range.lowerBound, matchesWeekdays(c, rule) { out.append(c) }
            current = nextRaw(after: c, anchor: anchor, rule: rule)
            index += 1
        }
        return out
    }

    private static func matchesWeekdays(_ date: Date, _ rule: RecurrenceRule) -> Bool {
        guard rule.frequency == .weekly, !rule.weekdays.isEmpty else { return true }
        return rule.weekdays.contains(Weekday(rawValue: rule.calendar.component(.weekday, from: date))!)
    }

    private static func settingTime(_ day: Date, _ time: DateComponents, _ cal: Calendar) -> Date {
        var c = cal.dateComponents([.year, .month, .day], from: day)
        c.hour = time.hour; c.minute = time.minute; c.second = time.second
        // For a nonexistent local time (spring-forward gap) Calendar moves forward, which is what users expect.
        return cal.date(from: c) ?? day
    }

    private static func startOfWeek(_ date: Date, _ cal: Calendar) -> Date {
        cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
    }
}
