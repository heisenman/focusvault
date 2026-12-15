import Foundation
import Testing
@testable import FocusVaultCore

struct FakeTask: TaskSnapshot {
    var title = "t"
    var dueDate: Date? = nil
    var startDate: Date? = nil
    var isCompleted = false
    var isClassified = true
    var isArchived = false
    var isTrashed = false
    var priority = 0
    var createdAt = Date(timeIntervalSince1970: 0)
    var updatedAt = Date(timeIntervalSince1970: 0)
    var sortKey: Double = 0
}

@Suite struct SmartListTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12))! }
    func day(_ d: Int, _ h: Int = 9) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }

    func lists(for t: FakeTask, hasTime: Bool = true) -> Set<SmartList> {
        Set(SmartList.allCases.filter {
            $0.contains(t, effectiveDue: effectiveDueDate(t.dueDate, hasTime: hasTime, calendar: cal), now: now, calendar: cal)
        })
    }

    @Test func membership() {
        #expect(lists(for: FakeTask(isClassified: false)) == [.inbox, .all])
        #expect(lists(for: FakeTask(dueDate: day(14, 18))) == [.today, .all])
        #expect(lists(for: FakeTask(dueDate: day(13))) == [.today, .overdue, .all])
        #expect(lists(for: FakeTask(dueDate: day(16))) == [.upcoming, .all])
        #expect(lists(for: FakeTask(dueDate: day(30))) == [.all])
        #expect(lists(for: FakeTask(dueDate: day(13), isCompleted: true)) == [.completed])
        #expect(lists(for: FakeTask(dueDate: day(13), isTrashed: true)).isEmpty)
        #expect(lists(for: FakeTask(isArchived: true)).isEmpty)
    }

    @Test func dateOnlyTaskIsNotOverdueUntilDayEnds() {
        // Due "today" with no time, at noon: not overdue yet.
        #expect(!lists(for: FakeTask(dueDate: day(14, 0)), hasTime: false).contains(.overdue))
        // With an explicit 09:00 time, at noon: overdue.
        #expect(lists(for: FakeTask(dueDate: day(14, 9)), hasTime: true).contains(.overdue))
    }

    @Test func sorting() {
        let a = FakeTask(title: "banana", dueDate: day(20), priority: 1, createdAt: day(1), updatedAt: day(5), sortKey: 2)
        let b = FakeTask(title: "Apple", dueDate: nil, priority: 3, createdAt: day(2), updatedAt: day(3), sortKey: 1)
        let c = FakeTask(title: "cherry", dueDate: day(15), priority: 0, createdAt: day(3), updatedAt: day(4), sortKey: 3)
        func order(_ s: TaskSort) -> [String] { [a, b, c].sorted(by: s.areInIncreasingOrder).map(\.title) }
        #expect(order(.manual) == ["Apple", "banana", "cherry"])
        #expect(order(.dueDate) == ["cherry", "banana", "Apple"])   // undated last
        #expect(order(.priority) == ["Apple", "banana", "cherry"])
        #expect(order(.alphabetical) == ["Apple", "banana", "cherry"])
        #expect(order(.created) == ["cherry", "Apple", "banana"])
        #expect(order(.modified) == ["banana", "cherry", "Apple"])
    }

    @Test func progress() {
        #expect(completionFraction(done: 1, total: 4) == 0.25)
        #expect(completionFraction(done: 0, total: 0) == nil)
    }
}

@Suite struct ReminderPlanningTests {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func r(_ id: String, _ offset: TimeInterval) -> PlannedReminder {
        PlannedReminder(identifier: id, taskID: UUID(), fireDate: now.addingTimeInterval(offset))
    }

    @Test func diffAgainstPending() {
        let plan = ReminderPlanner.plan(desired: [r("a", 60), r("b", 120), r("past", -60)],
                                        pendingIdentifiers: ["a", "stale"], now: now)
        #expect(plan.toAdd.map(\.identifier) == ["b"])
        #expect(plan.toRemove == ["stale"])
        #expect(plan.deferred.isEmpty)
    }

    @Test func respectsSystemLimitKeepingSoonest() {
        let desired = (0..<100).map { r("r\($0)", TimeInterval(100 - $0) * 60) }  // r99 is soonest
        let plan = ReminderPlanner.plan(desired: desired, pendingIdentifiers: [], now: now)
        #expect(plan.toAdd.count == ReminderPlanner.budget)
        #expect(plan.deferred.count == 40)
        #expect(plan.toAdd.first?.identifier == "r99")
        #expect(plan.toAdd.allSatisfy { a in plan.deferred.allSatisfy { a.fireDate <= $0.fireDate } })
    }

    @Test func triggerComputation() {
        let due = now
        #expect(ReminderTrigger.beforeDue(minutes: 30).fireDate(due: due) == now.addingTimeInterval(-1800))
        #expect(ReminderTrigger.beforeDue(minutes: 30).fireDate(due: nil) == nil)
        #expect(ReminderTrigger.absolute(now).fireDate(due: nil) == now)
    }

    @Test func privacy() {
        #expect(NotificationPrivacy.hidden.content(title: "Secret", details: "x").title == "FocusVault")
        #expect(NotificationPrivacy.titleOnly.content(title: "T", details: "x").body == "")
    }
}
