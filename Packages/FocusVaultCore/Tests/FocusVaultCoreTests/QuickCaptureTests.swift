import Foundation
import Testing
@testable import FocusVaultCore

@Suite struct QuickCaptureTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    // Monday 2026-12-14 10:00 UTC
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 10))! }
    func c(_ d: Date?) -> DateComponents? { d.map { cal.dateComponents([.month, .day, .hour, .minute], from: $0) } }

    @Test func plainTitle() {
        let r = QuickCaptureParser.parse("Buy milk", now: now, calendar: cal)
        #expect(r == QuickCaptureResult(title: "Buy milk", quadrant: nil, tags: [], dueDate: nil, hasTime: false))
    }

    @Test func allTokens() {
        let r = QuickCaptureParser.parse("Call dentist tomorrow 9:30am !1 #health #Health", now: now, calendar: cal)
        #expect(r.title == "Call dentist")
        #expect(r.quadrant == .doFirst)
        #expect(r.tags == ["health"])
        #expect(c(r.dueDate)?.day == 15 && c(r.dueDate)?.hour == 9 && c(r.dueDate)?.minute == 30)
        #expect(r.hasTime)
    }

    @Test func weekdaysAndTimes() {
        #expect(c(QuickCaptureParser.parse("x fri", now: now, calendar: cal).dueDate)?.day == 18)
        #expect(c(QuickCaptureParser.parse("x mon", now: now, calendar: cal).dueDate)?.day == 21)  // next Monday
        let pm = QuickCaptureParser.parse("x 2pm", now: now, calendar: cal)
        #expect(c(pm.dueDate)?.day == 14 && c(pm.dueDate)?.hour == 14)
        #expect(c(QuickCaptureParser.parse("x 12am", now: now, calendar: cal).dueDate)?.hour == 0)
        #expect(c(QuickCaptureParser.parse("x 17:05", now: now, calendar: cal).dueDate)?.minute == 5)
    }

    @Test func nonTokensStayInTitle() {
        let r = QuickCaptureParser.parse("Read chapter 3 of #1 book !5 13pm", now: now, calendar: cal)
        #expect(r.title == "Read chapter 3 of book !5 13pm")
        #expect(r.tags == ["1"])
        #expect(r.quadrant == nil && r.dueDate == nil)
        // Only tokens: keep the raw text rather than an empty title.
        #expect(QuickCaptureParser.parse("today", now: now, calendar: cal).title == "today")
    }
}
