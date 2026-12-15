import Foundation
import Testing
@testable import FocusVaultCore

@Suite struct RecurrenceTests {
    let ny = TimeZone(identifier: "America/New_York")!
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = ny; return c }

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func comps(_ d: Date) -> DateComponents { cal.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: d) }

    @Test func dailyKeepsWallClockAcrossSpringForward() throws {
        // DST starts 2026-03-08 in New York.
        let rule = RecurrenceRule(frequency: .daily, timeZone: ny)
        let anchor = date(2026, 3, 7)
        let next = try #require(RecurrenceEngine.nextRaw(after: anchor, anchor: anchor, rule: rule))
        #expect(comps(next).day == 8)
        #expect(comps(next).hour == 9)
        #expect(next.timeIntervalSince(anchor) == 23 * 3600)   // only 23 real hours that day
    }

    @Test func dailyKeepsWallClockAcrossFallBack() throws {
        let rule = RecurrenceRule(frequency: .daily, timeZone: ny)
        let anchor = date(2026, 10, 31)
        let next = try #require(RecurrenceEngine.nextRaw(after: anchor, anchor: anchor, rule: rule))
        #expect(comps(next).hour == 9)
        #expect(next.timeIntervalSince(anchor) == 25 * 3600)
    }

    @Test func weekdaysSkipWeekend() throws {
        let rule = RecurrenceRule.weekdaysOnly(timeZone: ny)
        let friday = date(2026, 12, 11)
        #expect(comps(friday).weekday == 6)
        let next = try #require(RecurrenceEngine.nextRaw(after: friday, anchor: friday, rule: rule))
        #expect(comps(next).weekday == 2)
        #expect(comps(next).day == 14)
    }

    @Test func selectedWeekdaysEveryOtherWeek() throws {
        let rule = RecurrenceRule(frequency: .weekly, interval: 2, weekdays: [.tuesday, .thursday], timeZone: ny)
        let anchor = date(2026, 12, 1)   // Tuesday
        let dates = RecurrenceEngine.occurrences(anchor: anchor, rule: rule, in: anchor..<date(2027, 1, 1))
        let days = dates.map { comps($0).day! }
        #expect(days == [1, 3, 15, 17, 29, 31])
    }

    @Test func monthlyClampsWithoutDrift() throws {
        let rule = RecurrenceRule(frequency: .monthly, timeZone: ny)
        let anchor = date(2027, 1, 31)
        var d = anchor
        var got: [Int] = []
        for _ in 0..<3 {
            d = try #require(RecurrenceEngine.nextRaw(after: d, anchor: anchor, rule: rule))
            got.append(comps(d).day!)
        }
        #expect(got == [28, 31, 30])   // Feb 28, Mar 31, Apr 30 — not 28, 28, 28
    }

    @Test func yearlyLeapDay() throws {
        let rule = RecurrenceRule(frequency: .yearly, timeZone: ny)
        let anchor = date(2028, 2, 29)
        let next = try #require(RecurrenceEngine.nextRaw(after: anchor, anchor: anchor, rule: rule))
        #expect(comps(next).month == 2 && comps(next).day == 28)
        let after4 = try #require(RecurrenceEngine.occurrences(anchor: anchor, rule: rule, in: anchor..<date(2033, 1, 1)).last)
        #expect(comps(after4).year == 2032 && comps(after4).day == 29)
    }

    @Test func endAfterCount() {
        let rule = RecurrenceRule(frequency: .daily, end: .afterOccurrences(3), timeZone: ny)
        let a = date(2026, 1, 1)
        let now = date(2025, 12, 1)
        #expect(RecurrenceEngine.next(after: a, anchor: a, rule: rule, completedCount: 1, now: now) != nil)
        #expect(RecurrenceEngine.next(after: a, anchor: a, rule: rule, completedCount: 3, now: now) == nil)
    }

    @Test func endOnDateIsInclusiveOfThatDay() {
        let rule = RecurrenceRule(frequency: .daily, end: .onDate(date(2026, 1, 3, 0)), timeZone: ny)
        let a = date(2026, 1, 2)
        let now = date(2025, 12, 1)
        #expect(RecurrenceEngine.next(after: a, anchor: a, rule: rule, completedCount: 1, now: now) != nil) // Jan 3, 9:00
        #expect(RecurrenceEngine.next(after: date(2026, 1, 3), anchor: a, rule: rule, completedCount: 2, now: now) == nil)
    }

    @Test func missedOccurrencesSkipToFuture() throws {
        let rule = RecurrenceRule(frequency: .daily, timeZone: ny, missedPolicy: .skipToNext)
        let a = date(2026, 12, 1)
        let now = date(2026, 12, 10, 12)
        let next = try #require(RecurrenceEngine.next(after: a, anchor: a, rule: rule, completedCount: 1, now: now))
        #expect(comps(next).day == 11)
    }

    @Test func missedOccurrencesCatchUp() throws {
        let rule = RecurrenceRule(frequency: .daily, timeZone: ny, missedPolicy: .catchUp)
        let a = date(2026, 12, 1)
        let next = try #require(RecurrenceEngine.next(after: a, anchor: a, rule: rule, completedCount: 1, now: date(2026, 12, 10)))
        #expect(comps(next).day == 2)
    }

    @Test func occurrenceKeyIsStableAndDayBased() {
        let rule = RecurrenceRule(frequency: .daily, timeZone: ny)
        let series = UUID()
        let k1 = RecurrenceEngine.occurrenceKey(seriesID: series, date: date(2026, 12, 14, 9), rule: rule)
        let k2 = RecurrenceEngine.occurrenceKey(seriesID: series, date: date(2026, 12, 14, 23), rule: rule)
        let k3 = RecurrenceEngine.occurrenceKey(seriesID: series, date: date(2026, 12, 15, 0, 30), rule: rule)
        #expect(k1 == k2)        // same local day → same occurrence (dedup)
        #expect(k1 != k3)
        #expect(k1.hasSuffix("|2026-12-14"))
    }

    @Test func dedupAcrossSimulatedRestarts() throws {
        // Simulate completing the same occurrence twice (e.g. double tap / relaunch replay):
        // generating keys for the next occurrence yields the same key, so only one task is created.
        let rule = RecurrenceRule(frequency: .weekly, weekdays: [.monday], timeZone: ny)
        let series = UUID()
        let a = date(2026, 12, 14)
        var existingKeys: Set<String> = [RecurrenceEngine.occurrenceKey(seriesID: series, date: a, rule: rule)]
        var created = 0
        for _ in 0..<3 {
            let n = try #require(RecurrenceEngine.next(after: a, anchor: a, rule: rule, completedCount: 1, now: a))
            if existingKeys.insert(RecurrenceEngine.occurrenceKey(seriesID: series, date: n, rule: rule)).inserted { created += 1 }
        }
        #expect(created == 1)
    }

    @Test func ruleRoundTripsThroughJSON() throws {
        let rule = RecurrenceRule(frequency: .weekly, interval: 3, weekdays: [.monday, .friday], end: .afterOccurrences(5), timeZone: ny)
        let data = try JSONEncoder().encode(rule)
        #expect(try JSONDecoder().decode(RecurrenceRule.self, from: data) == rule)
        #expect(rule.summary == "Every 3 weeks on Mon, Fri, 5 times")
        #expect(RecurrenceRule.weekdaysOnly().summary == "Every weekday")
    }
}
