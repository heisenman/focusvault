import XCTest
import SwiftData
import FocusVaultCore
@testable import FocusVault

/// Integration tests against real SwiftData persistence (on-disk store in a temp directory).
@MainActor
final class TaskServiceTests: XCTestCase {
    var paths: AppPaths!
    var env: AppEnvironment!

    override func setUp() async throws {
        paths = AppPaths.temporary()
        try paths.prepare()
        env = try makeEnv(paths)
    }

    override func tearDown() async throws {
        env = nil
        try? FileManager.default.removeItem(at: paths.root)
    }

    private func makeEnv(_ paths: AppPaths) throws -> AppEnvironment {
        let container = try PersistenceController.makeContainer(paths: paths)
        let defaults = UserDefaults(suiteName: "tests-\(UUID())")!
        return AppEnvironment(paths: paths, container: container, settings: SettingsStore(defaults: defaults),
                              searchIndex: try SearchIndex(url: nil), notificationsEnabled: false)
    }

    func testQuadrantMoveUpdatesFlagsAndFlagsUpdateQuadrant() {
        let t = env.tasks.create(title: "A", classification: Classification(quadrant: .schedule))
        XCTAssertEqual(t.quadrant, .schedule)
        env.tasks.move(t, to: .delegate)
        XCTAssertTrue(t.isUrgent); XCTAssertFalse(t.isImportant)
        env.tasks.setImportant(t, true)
        XCTAssertEqual(t.quadrant, .doFirst)
        env.tasks.setUrgent(t, false)
        XCTAssertEqual(t.quadrant, .schedule)
        XCTAssertEqual(env.tasks.tasks(in: .schedule).map(\.id), [t.id])
    }

    func testInboxTasksNeverAppearInMatrix() {
        let t = env.tasks.create(title: "Unsorted")
        XCTAssertNil(t.quadrant)
        for q in Quadrant.allCases { XCTAssertTrue(env.tasks.tasks(in: q).isEmpty) }
        XCTAssertEqual(env.tasks.inboxTasks().map(\.id), [t.id])
        env.tasks.move(t, to: .eliminate)
        XCTAssertTrue(env.tasks.inboxTasks().isEmpty)
    }

    func testManualOrderPersistsAcrossRestart() throws {
        let a = env.tasks.create(title: "a", classification: Classification(quadrant: .doFirst))
        let b = env.tasks.create(title: "b", classification: Classification(quadrant: .doFirst))
        let c = env.tasks.create(title: "c", classification: Classification(quadrant: .doFirst))
        // New tasks are prepended: c, b, a
        XCTAssertEqual(env.tasks.tasks(in: .doFirst).map(\.title), ["c", "b", "a"])
        env.tasks.reorder(env.tasks.tasks(in: .doFirst), from: IndexSet(integer: 0), to: 3)
        XCTAssertEqual(env.tasks.tasks(in: .doFirst).map(\.title), ["b", "a", "c"])
        // Drop "a" before "b" via the matrix drop path.
        env.tasks.move(a, to: .doFirst, before: b)
        XCTAssertEqual(env.tasks.tasks(in: .doFirst).map(\.title), ["a", "b", "c"])
        _ = c

        // Restart: new container on the same store.
        env = nil
        env = try makeEnv(paths)
        XCTAssertEqual(env.tasks.tasks(in: .doFirst).map(\.title), ["a", "b", "c"])
    }

    func testRecurringCompletionCreatesExactlyOneNextOccurrence() throws {
        let due = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
        let t = env.tasks.create(title: "Water plants", classification: Classification(quadrant: .schedule), dueDate: due, hasDueTime: true)
        t.recurrence = RecurrenceRule(frequency: .daily)
        t.checklist.append(ChecklistItem(text: "Ferns", sortKey: 1))
        env.tasks.complete(t)
        // Simulate a replay (double tap, relaunch, restored backup): must not duplicate.
        env.tasks.reopen(t)
        env.tasks.complete(t)
        XCTAssertNil(env.tasks.spawnNextOccurrence(after: t))

        let all = try env.context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { $0.title == "Water plants" }))
        XCTAssertEqual(all.count, 2)
        let next = try XCTUnwrap(all.first { !$0.isCompleted })
        XCTAssertEqual(next.seriesID, t.seriesID)
        XCTAssertEqual(next.occurrenceIndex, 2)
        XCTAssertEqual(next.quadrant, .schedule)
        XCTAssertEqual(next.checklist.map(\.text), ["Ferns"])
        XCTAssertFalse(next.checklist[0].isDone)
        XCTAssertEqual(Calendar.current.dateComponents([.hour, .minute], from: next.dueDate!),
                       Calendar.current.dateComponents([.hour, .minute], from: due))
    }

    func testSubtaskProgressAndCascadeDelete() throws {
        let parent = env.tasks.create(title: "Parent", classification: Classification(quadrant: .doFirst))
        let s1 = env.tasks.create(title: "one", parent: parent)
        _ = env.tasks.create(title: "two", parent: parent)
        XCTAssertEqual(parent.progress, 0)
        env.tasks.complete(s1)
        XCTAssertEqual(parent.progress, 0.5)
        XCTAssertTrue(env.tasks.tasks(in: .doFirst).allSatisfy { $0.parent == nil })
        env.tasks.deletePermanently(parent)
        XCTAssertEqual(try env.context.fetchCount(FetchDescriptor<TaskItem>()), 0)
    }

    func testTrashArchiveRestore() {
        let t = env.tasks.create(title: "x", classification: Classification(quadrant: .eliminate))
        env.tasks.trash(t)
        XCTAssertTrue(env.tasks.tasks(in: .eliminate).isEmpty)
        env.tasks.restore(t)
        XCTAssertEqual(env.tasks.tasks(in: .eliminate).count, 1)
        env.tasks.archive(t)
        XCTAssertTrue(env.tasks.tasks(in: .eliminate).isEmpty)
        env.tasks.unarchive(t)
        XCTAssertEqual(env.tasks.tasks(in: .eliminate).count, 1)
    }

    func testDuplicateIsDeepAndIndependent() {
        let t = env.tasks.create(title: "Orig", classification: Classification(quadrant: .delegate))
        env.tasks.create(title: "sub", parent: t)
        t.checklist.append(ChecklistItem(text: "item", sortKey: 1))
        let copy = env.tasks.duplicate(t)
        XCTAssertNotEqual(copy.id, t.id)
        XCTAssertEqual(copy.quadrant, .delegate)
        XCTAssertEqual(copy.orderedSubtasks.map(\.title), ["sub"])
        XCTAssertNotEqual(copy.orderedSubtasks[0].id, t.orderedSubtasks[0].id)
        XCTAssertEqual(copy.checklist.count, 1)
    }

    func testUrgencyRuleOnlyWhenEnabled() {
        let soon = Calendar.current.date(byAdding: .day, value: 1, to: .now)!
        let t = env.tasks.create(title: "Due soon", classification: Classification(quadrant: .schedule), dueDate: soon)
        XCTAssertEqual(t.quadrant, .schedule, "Due dates must not change urgency by default")
        env.settings.settings.urgencyRule = UrgencyAutomationRule(isEnabled: true, withinDays: 2)
        env.tasks.applyUrgencyRuleToAll()
        XCTAssertEqual(t.quadrant, .doFirst)
        XCTAssertNotNil(t.urgencyAutoSetAt)
    }

    func testQuickCaptureCreatesTagsOnce() {
        let a = env.tasks.quickCapture("Pay rent tomorrow !1 #home", defaultQuadrant: nil)
        let b = env.tasks.quickCapture("Fix sink #Home", defaultQuadrant: .schedule)
        XCTAssertEqual(a?.quadrant, .doFirst)
        XCTAssertEqual(b?.quadrant, .schedule)
        XCTAssertEqual(a?.tags.first?.id, b?.tags.first?.id)
        XCTAssertNotNil(a?.dueDate)
    }

    func testSearchIndexReflectsEditsAndDeletes() async throws {
        let t = env.tasks.create(title: "Calibrate oscilloscope", classification: Classification(quadrant: .doFirst))
        try await Task.sleep(for: .milliseconds(200))
        var hits = await env.search.search("oscillo", kinds: [.task], includeArchived: false)
        XCTAssertEqual(hits.map(\.id), [t.id])
        t.title = "Calibrate multimeter"
        env.tasks.didChange(t)
        try await Task.sleep(for: .milliseconds(200))
        hits = await env.search.search("oscillo", kinds: [.task], includeArchived: false)
        XCTAssertTrue(hits.isEmpty)
        env.tasks.deletePermanently(t)
        try await Task.sleep(for: .milliseconds(200))
        hits = await env.search.search("multimeter", kinds: [.task], includeArchived: true)
        XCTAssertTrue(hits.isEmpty)
    }

    func testFileImportIsAppLocalAndRecoverable() async throws {
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("report-\(UUID()).pdf")
        try Data("%PDF-1.4 test".utf8).write(to: src)
        let imported = try await env.fileStore.importFile(from: src)
        XCTAssertTrue(imported.relativePath.hasPrefix("Attachments/"))
        let exists = await env.fileStore.exists(imported.relativePath)
        XCTAssertTrue(exists)
        XCTAssertEqual(imported.displayName, src.lastPathComponent)
        // No Attachment row was inserted (simulated crash) → recovery reports it as an orphan.
        let report = await env.fileStore.recover(knownPaths: [])
        XCTAssertEqual(report.orphanFiles, [imported.relativePath])
    }
}
