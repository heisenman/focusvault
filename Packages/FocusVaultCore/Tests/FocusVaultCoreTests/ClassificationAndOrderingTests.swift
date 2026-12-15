import Foundation
import Testing
@testable import FocusVaultCore

@Suite struct QuadrantRules {
    @Test(arguments: Quadrant.allCases)
    func quadrantRoundTripsThroughFlags(_ q: Quadrant) {
        let c = Classification(quadrant: q)
        #expect(c.isClassified)
        #expect(c.quadrant == q)
        #expect(Quadrant(isUrgent: q.isUrgent, isImportant: q.isImportant) == q)
    }

    @Test func flagChangesMoveQuadrant() {
        var c = Classification(quadrant: .schedule)          // not urgent, important
        c = c.settingUrgent(true)
        #expect(c.quadrant == .doFirst)
        c = c.settingImportant(false)
        #expect(c.quadrant == .delegate)
        c = c.settingUrgent(false)
        #expect(c.quadrant == .eliminate)
    }

    @Test func inboxTasksHaveNoQuadrant() {
        #expect(Classification.inbox.quadrant == nil)
        // Setting a flag classifies the task.
        #expect(Classification.inbox.settingImportant(true).quadrant == .schedule)
    }

    @Test func urgencyRuleOffByDefaultNeverChangesAnything() {
        let rule = UrgencyAutomationRule()
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        #expect(rule.apply(to: Classification(quadrant: .schedule), dueDate: now, isCompleted: false, now: now, calendar: cal) == nil)
    }

    @Test func urgencyRuleRaisesButNeverClears() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let rule = UrgencyAutomationRule(isEnabled: true, withinDays: 2)
        let now = cal.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 9))!
        let inTwoDays = cal.date(from: DateComponents(year: 2026, month: 3, day: 12, hour: 23))!
        let inThreeDays = cal.date(from: DateComponents(year: 2026, month: 3, day: 13, hour: 0))!
        let sched = Classification(quadrant: .schedule)
        #expect(rule.apply(to: sched, dueDate: inTwoDays, isCompleted: false, now: now, calendar: cal)?.quadrant == .doFirst)
        #expect(rule.apply(to: sched, dueDate: inThreeDays, isCompleted: false, now: now, calendar: cal) == nil)
        // Never classifies Inbox items, never touches completed tasks or undated tasks.
        #expect(rule.apply(to: .inbox, dueDate: inTwoDays, isCompleted: false, now: now, calendar: cal) == nil)
        #expect(rule.apply(to: sched, dueDate: inTwoDays, isCompleted: true, now: now, calendar: cal) == nil)
        #expect(rule.apply(to: sched, dueDate: nil, isCompleted: false, now: now, calendar: cal) == nil)
        // Already urgent: nothing to do.
        #expect(rule.apply(to: Classification(quadrant: .doFirst), dueDate: inTwoDays, isCompleted: false, now: now, calendar: cal) == nil)
    }
}

@Suite struct ManualOrdering {
    @Test func midpointInsertion() {
        #expect(Ordering.key(between: nil, and: nil) == Ordering.step)
        #expect(Ordering.key(between: 1024, and: 2048) == 1536)
        #expect(Ordering.key(between: 1024, and: nil) == 2048)
        #expect(Ordering.key(between: nil, and: 1024) == 0)
    }

    @Test func moveDownAndUpMatchesOnMoveSemantics() throws {
        let keys: [Double] = [1, 2, 3, 4]
        // Move item 0 to after item 2 (onMove destination 3) → between 3 and 4
        #expect(Ordering.keyForMove(keys: keys, from: 0, to: 3) == 3.5)
        // Move item 3 to the top
        #expect(Ordering.keyForMove(keys: keys, from: 3, to: 0) == 1 - Ordering.step)
        // Move to the end
        #expect(Ordering.keyForMove(keys: keys, from: 1, to: 4) == 4 + Ordering.step)
    }

    @Test func repeatedBisectionEventuallyRequestsRebalance() {
        var lo = 1.0, hi = 2.0
        var iterations = 0
        while !Ordering.needsRebalance(before: lo, after: hi) {
            hi = Ordering.key(between: lo, and: hi)
            iterations += 1
            #expect(iterations < 100)
        }
        #expect(Ordering.keyForMove(keys: [lo, hi, 3], from: 2, to: 1) == nil)
        #expect(Ordering.rebalanced(count: 3) == [1024, 2048, 3072])
    }

    @Test func moveProducesStrictlyOrderedSequence() throws {
        var items: [(name: String, key: Double)] = (0..<10).map { ("t\($0)", Double($0 + 1) * Ordering.step) }
        // Perform many random-ish moves, re-sorting by key each time, and verify the moved item lands where requested.
        let moves = [(9, 0), (0, 10), (5, 2), (2, 7), (3, 3), (8, 1)]
        for (from, to) in moves {
            let keys = items.map(\.key)
            let moved = items[from].name
            let newKey = try #require(Ordering.keyForMove(keys: keys, from: from, to: to))
            items[from].key = newKey
            items.sort { $0.key < $1.key }
            let expectedIndex = to > from ? to - 1 : to
            #expect(items[expectedIndex].name == moved)
        }
    }
}
