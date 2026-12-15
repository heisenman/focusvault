import Foundation

/// Parses single-field quick capture text. Recognised tokens (removed from the title):
///   `!1` … `!4`       quadrant (Q1 Do First … Q4 Eliminate)
///   `#tag`            tag (letters, digits, - and _)
///   `today`, `tomorrow`, `tod`, `tmr`   due date (case-insensitive, whole word)
///   `mon` … `sun`, `monday` … `sunday`  next such weekday (today counts only if `next` isn't used)
///   `9am`, `9:30pm`, `14:00`  due time (implies today if no date given)
/// Anything else stays in the title. Tokens are only recognised as whole words.
public struct QuickCaptureResult: Equatable, Sendable {
    public var title: String
    public var quadrant: Quadrant?
    public var tags: [String]
    public var dueDate: Date?
    public var hasTime: Bool
}

public enum QuickCaptureParser {
    public static func parse(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> QuickCaptureResult {
        var titleWords: [String] = []
        var quadrant: Quadrant?
        var tags: [String] = []
        var day: Date?
        var time: (h: Int, m: Int)?

        let words = input.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        for word in words {
            let lower = word.lowercased()
            if lower.count == 2, lower.first == "!", let n = Int(String(lower.last!)), let q = Quadrant(rawValue: n) {
                quadrant = q; continue
            }
            if word.count > 1, word.first == "#" {
                let tag = String(word.dropFirst())
                if tag.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
                    if !tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { tags.append(tag) }
                    continue
                }
            }
            if let d = relativeDay(lower, now: now, calendar: calendar) { day = d; continue }
            if let t = parseTime(lower) { time = t; continue }
            titleWords.append(word)
        }

        var due: Date? = day.map { calendar.startOfDay(for: $0) }
        if let time {
            let base = due ?? calendar.startOfDay(for: now)
            due = calendar.date(bySettingHour: time.h, minute: time.m, second: 0, of: base)
        }
        let title = titleWords.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return QuickCaptureResult(title: title.isEmpty ? input.trimmingCharacters(in: .whitespaces) : title,
                                  quadrant: quadrant, tags: tags, dueDate: due, hasTime: time != nil)
    }

    static func relativeDay(_ w: String, now: Date, calendar: Calendar) -> Date? {
        switch w {
        case "today", "tod": return now
        case "tomorrow", "tmr", "tmrw": return calendar.date(byAdding: .day, value: 1, to: now)
        default: break
        }
        let names = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7,
                     "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
                     "tues": 3, "thur": 5, "thurs": 5]
        guard let wd = names[w] else { return nil }
        let today = calendar.component(.weekday, from: now)
        var delta = (wd - today + 7) % 7
        if delta == 0 { delta = 7 }     // "mon" on a Monday means next Monday
        return calendar.date(byAdding: .day, value: delta, to: now)
    }

    static func parseTime(_ w: String) -> (h: Int, m: Int)? {
        var s = w
        var meridiem: String?
        for suffix in ["am", "pm"] where s.hasSuffix(suffix) { meridiem = suffix; s.removeLast(2) }
        let parts = s.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let h = Int(parts[0]), parts[0].count <= 2 else { return nil }
        let m = parts.count == 2 ? Int(parts[1]) : 0
        guard let m, (0..<60).contains(m), parts.count == 1 || parts[1].count == 2 else { return nil }
        if let meridiem {
            guard (1...12).contains(h) else { return nil }
            return (meridiem == "pm" ? (h % 12) + 12 : h % 12, m)
        }
        // Bare numbers like "3" are not times (too ambiguous); require "hh:mm" for 24h.
        guard parts.count == 2, (0..<24).contains(h) else { return nil }
        return (h, m)
    }
}
