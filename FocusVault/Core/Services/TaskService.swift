import Foundation
import SwiftData
import FocusVaultCore

/// All task mutations go through here, so classification, ordering, recurrence, reminders,
/// search indexing and activity stay consistent no matter which screen made the change.
@MainActor
final class TaskService {
    let context: ModelContext
    let settings: SettingsStore
    let reminders: ReminderService
    let search: SearchService

    init(context: ModelContext, settings: SettingsStore, reminders: ReminderService, search: SearchService) {
        self.context = context
        self.settings = settings
        self.reminders = reminders
        self.search = search
    }

    // MARK: Queries

    /// Live root tasks in a quadrant, in manual order.
    func tasks(in quadrant: Quadrant, includeCompleted: Bool = false, project: Project? = nil) -> [TaskItem] {
        let urgent = quadrant.isUrgent, important = quadrant.isImportant
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate {
                $0.isClassified && $0.isUrgent == urgent && $0.isImportant == important &&
                    $0.parent == nil && $0.trashedAt == nil && $0.archivedAt == nil
            },
            sortBy: [SortDescriptor(\.sortKey)]
        )
        let all = (try? context.fetch(descriptor)) ?? []
        return all.filter { (includeCompleted || !$0.isCompleted) && (project == nil || $0.project?.id == project?.id) }
    }

    func inboxTasks() -> [TaskItem] {
        let d = FetchDescriptor<TaskItem>(
            predicate: #Predicate { !$0.isClassified && $0.parent == nil && $0.trashedAt == nil && $0.archivedAt == nil && !$0.isCompleted },
            sortBy: [SortDescriptor(\.sortKey)])
        return (try? context.fetch(d)) ?? []
    }

    func task(id: UUID) -> TaskItem? {
        var d = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    private func sortKeys(for classification: Classification, excluding: TaskItem? = nil) -> [Double] {
        let list = classification.quadrant.map { tasks(in: $0, includeCompleted: true) } ?? inboxTasks()
        return list.filter { $0.id != excluding?.id }.map(\.sortKey)
    }

    // MARK: Create

    @discardableResult
    func create(title: String, classification: Classification = .inbox, dueDate: Date? = nil, hasDueTime: Bool = false,
                project: Project? = nil, tags: [Tag] = [], parent: TaskItem? = nil, details: String = "") -> TaskItem {
        let key: Double
        if let parent {
            key = Ordering.keyForAppend(after: parent.orderedSubtasks.last?.sortKey)
        } else {
            // New tasks go to the top of their quadrant so they're visible immediately.
            key = Ordering.keyForPrepend(before: sortKeys(for: classification).min())
        }
        let task = TaskItem(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                            details: details, classification: parent == nil ? classification : .inbox,
                            dueDate: dueDate, hasDueTime: hasDueTime, sortKey: key)
        context.insert(task)
        task.project = project ?? parent?.project
        task.tags = tags
        task.parent = parent
        if let parent { task.isClassified = parent.isClassified; task.isUrgent = parent.isUrgent; task.isImportant = parent.isImportant }
        if let m = settings.settings.defaultReminderMinutesBeforeDue, dueDate != nil, parent == nil {
            task.reminders.append(ReminderItem(minutesBeforeDue: m))
        }
        applyUrgencyRule(to: task)
        log(.created, task)
        didChange(task)
        return task
    }

    /// Creates a task from quick-capture text ("Call Sam tomorrow 9am !1 #work").
    @discardableResult
    func quickCapture(_ text: String, defaultQuadrant: Quadrant?, project: Project? = nil) -> TaskItem? {
        let parsed = QuickCaptureParser.parse(text)
        guard !parsed.title.isEmpty else { return nil }
        let q = parsed.quadrant ?? defaultQuadrant
        let tags = parsed.tags.map { TagService(context: context).findOrCreate(name: $0) }
        return create(title: parsed.title, classification: q.map(Classification.init(quadrant:)) ?? .inbox,
                      dueDate: parsed.dueDate, hasDueTime: parsed.hasTime, project: project, tags: tags)
    }

    // MARK: Classification and ordering

    /// Moves a task to a quadrant (updating its urgent/important flags), at the top of the
    /// destination or before `beforeTask` when dropped onto a specific row.
    func move(_ task: TaskItem, to quadrant: Quadrant, before beforeTask: TaskItem? = nil) {
        let target = Classification(quadrant: quadrant)
        let wasSame = task.classification == target
        let destination = tasks(in: quadrant, includeCompleted: true).filter { $0.id != task.id }
        if let beforeTask, let idx = destination.firstIndex(where: { $0.id == beforeTask.id }) {
            let prev = idx > 0 ? destination[idx - 1].sortKey : nil
            if Ordering.needsRebalance(before: prev, after: destination[idx].sortKey) {
                rebalance(destination)
                task.sortKey = Ordering.key(between: idx > 0 ? destination[idx - 1].sortKey : nil, and: destination[idx].sortKey)
            } else {
                task.sortKey = Ordering.key(between: prev, and: destination[idx].sortKey)
            }
        } else if !wasSame {
            task.sortKey = Ordering.keyForPrepend(before: destination.first?.sortKey)
        }
        task.classification = target
        task.urgencyAutoSetAt = nil
        for sub in task.subtasks { sub.classification = target }
        if !wasSame { log(.moved, task, "Moved to \(quadrant.title)") }
        didChange(task)
    }

    func setUrgent(_ task: TaskItem, _ value: Bool) {
        let c = task.classification.settingUrgent(value)
        if let q = c.quadrant { move(task, to: q) }
    }

    func setImportant(_ task: TaskItem, _ value: Bool) {
        let c = task.classification.settingImportant(value)
        if let q = c.quadrant { move(task, to: q) }
    }

    func sendToInbox(_ task: TaskItem) {
        task.classification = .inbox
        task.sortKey = Ordering.keyForPrepend(before: inboxTasks().first?.sortKey)
        didChange(task)
    }

    /// Reorders within a displayed list (SwiftUI `onMove` semantics). `list` must be the
    /// list exactly as displayed, sorted by sortKey.
    func reorder(_ list: [TaskItem], from source: IndexSet, to destination: Int) {
        guard let from = source.first else { return }
        let keys = list.map(\.sortKey)
        if let key = Ordering.keyForMove(keys: keys, from: from, to: destination) {
            list[from].sortKey = key
        } else {
            var reordered = list
            reordered.move(fromOffsets: source, toOffset: destination)
            rebalance(reordered)
        }
        list[from].touch()
        save()
    }

    private func rebalance(_ ordered: [TaskItem]) {
        for (task, key) in zip(ordered, Ordering.rebalanced(count: ordered.count)) { task.sortKey = key }
    }

    // MARK: Completion

    func toggleComplete(_ task: TaskItem) {
        task.isCompleted ? reopen(task) : complete(task)
    }

    func complete(_ task: TaskItem) {
        guard !task.isCompleted else { return }
        task.isCompleted = true
        task.completedAt = Date()
        task.touch()
        if task.parent == nil { spawnNextOccurrence(after: task) }
        log(.completed, task)
        didChange(task)
    }

    func reopen(_ task: TaskItem) {
        guard task.isCompleted else { return }
        task.isCompleted = false
        task.completedAt = nil
        task.touch()
        log(.reopened, task)
        didChange(task)
    }

    /// Creates the next occurrence of a recurring task, unless one with the same occurrence key
    /// already exists (protects against double completion, relaunch and restored backups).
    @discardableResult
    func spawnNextOccurrence(after task: TaskItem) -> TaskItem? {
        guard let rule = task.recurrence, let current = task.dueDate ?? task.startDate else { return nil }
        let series = task.seriesID ?? UUID()
        let anchor = task.seriesAnchor ?? current
        task.seriesID = series
        task.seriesAnchor = anchor
        if task.occurrenceKey == nil {
            task.occurrenceKey = RecurrenceEngine.occurrenceKey(seriesID: series, date: current, rule: rule)
        }
        guard let next = RecurrenceEngine.next(after: current, anchor: anchor, rule: rule,
                                               completedCount: task.occurrenceIndex, now: .now) else { return nil }
        let key = RecurrenceEngine.occurrenceKey(seriesID: series, date: next, rule: rule)
        let optionalKey: String? = key
        var existing = FetchDescriptor<TaskItem>(predicate: #Predicate { $0.occurrenceKey == optionalKey })
        existing.fetchLimit = 1
        if let found = try? context.fetch(existing), !found.isEmpty { return nil }

        let delta = next.timeIntervalSince(current)
        let copy = TaskItem(title: task.title, details: task.details, classification: task.classification,
                            priority: task.priority, dueDate: task.dueDate.map { _ in next }, hasDueTime: task.hasDueTime,
                            sortKey: Ordering.keyForPrepend(before: sortKeys(for: task.classification).min()))
        context.insert(copy)
        copy.notes = task.notes
        copy.startDate = task.startDate?.addingTimeInterval(delta)
        if task.dueDate == nil { copy.startDate = next }
        copy.estimatedMinutes = task.estimatedMinutes
        copy.recurrenceData = task.recurrenceData
        copy.seriesID = series
        copy.seriesAnchor = anchor
        copy.occurrenceIndex = task.occurrenceIndex + 1
        copy.occurrenceKey = key
        copy.project = task.project
        copy.tags = task.tags
        for item in task.orderedChecklist {
            copy.checklist.append(ChecklistItem(text: item.text, sortKey: item.sortKey))
        }
        for sub in task.orderedSubtasks {
            let s = TaskItem(title: sub.title, details: sub.details, classification: task.classification, sortKey: sub.sortKey)
            context.insert(s)
            s.notes = sub.notes
            s.parent = copy
        }
        for r in task.reminders {
            if let m = r.minutesBeforeDue { copy.reminders.append(ReminderItem(minutesBeforeDue: m)) }
            else if let d = r.date { copy.reminders.append(ReminderItem(date: d.addingTimeInterval(delta))) }
        }
        for link in task.pageLinks {
            if let page = link.page { context.insert(TaskPageLink(task: copy, page: page, blockID: nil)) }
        }
        log(.created, copy, "Next occurrence")
        didChange(copy)
        return copy
    }

    // MARK: Duplicate, archive, trash

    @discardableResult
    func duplicate(_ task: TaskItem) -> TaskItem {
        let copy = create(title: task.title + " (copy)", classification: task.classification, dueDate: task.dueDate,
                          hasDueTime: task.hasDueTime, project: task.project, tags: task.tags, parent: task.parent,
                          details: task.details)
        copy.notes = task.notes
        copy.priority = task.priority
        copy.startDate = task.startDate
        copy.estimatedMinutes = task.estimatedMinutes
        copy.recurrenceData = task.recurrenceData   // new series: seriesID stays nil until first completion
        copy.reminders = []
        for r in task.reminders {
            copy.reminders.append(r.minutesBeforeDue.map { ReminderItem(minutesBeforeDue: $0) } ?? ReminderItem(date: r.date ?? .now))
        }
        for item in task.orderedChecklist {
            let c = ChecklistItem(text: item.text, sortKey: item.sortKey); c.isDone = item.isDone
            copy.checklist.append(c)
        }
        for sub in task.orderedSubtasks { duplicateSubtree(sub, under: copy) }
        for link in task.pageLinks { if let page = link.page { context.insert(TaskPageLink(task: copy, page: page)) } }
        if let parent = task.parent { copy.sortKey = Ordering.key(between: task.sortKey, and: parent.orderedSubtasks.first { $0.sortKey > task.sortKey }?.sortKey) }
        didChange(copy)
        return copy
    }

    private func duplicateSubtree(_ sub: TaskItem, under parent: TaskItem) {
        let s = TaskItem(title: sub.title, details: sub.details, classification: parent.classification,
                         dueDate: sub.dueDate, hasDueTime: sub.hasDueTime, sortKey: sub.sortKey)
        context.insert(s)
        s.notes = sub.notes
        s.isCompleted = sub.isCompleted
        s.parent = parent
        for child in sub.orderedSubtasks { duplicateSubtree(child, under: s) }
    }

    func archive(_ task: TaskItem) { task.archivedAt = Date(); task.touch(); log(.archived, task); didChange(task) }
    func unarchive(_ task: TaskItem) { task.archivedAt = nil; task.touch(); log(.restored, task); didChange(task) }
    func trash(_ task: TaskItem) { task.trashedAt = Date(); task.touch(); log(.trashed, task); didChange(task) }

    func restore(_ task: TaskItem) {
        task.trashedAt = nil
        task.archivedAt = nil
        task.touch()
        log(.restored, task)
        didChange(task)
    }

    /// Permanent deletion. Cascades subtasks, checklist, reminders and page links; removes this
    /// task's attachment references (binaries are purged separately if no longer referenced).
    func deletePermanently(_ task: TaskItem) {
        let all = [task] + allDescendants(of: task)
        reminders.cancel(all.flatMap(\.reminders))
        for id in all.map(\.id) {
            search.remove(id: id)
            let refs = FetchDescriptor<AttachmentRef>(predicate: #Predicate { $0.ownerID == id })
            for r in (try? context.fetch(refs)) ?? [] { context.delete(r) }
        }
        context.delete(task)
        save()
    }

    func allDescendants(of task: TaskItem) -> [TaskItem] {
        task.subtasks.flatMap { [$0] + allDescendants(of: $0) }
    }

    // MARK: Bulk

    func bulk(_ tasks: [TaskItem], _ op: (TaskItem) -> Void) {
        for t in tasks { op(t) }
        save()
    }

    // MARK: Urgency rule

    func applyUrgencyRule(to task: TaskItem) {
        let rule = settings.settings.urgencyRule
        if let c = rule.apply(to: task.classification, dueDate: task.effectiveDue ?? task.dueDate,
                              isCompleted: task.isCompleted, now: .now, calendar: .current) {
            task.classification = c
            task.urgencyAutoSetAt = Date()
        }
    }

    /// Re-evaluates the rule for every open classified task (launch, foreground, setting change).
    func applyUrgencyRuleToAll() {
        guard settings.settings.urgencyRule.isEnabled else { return }
        let d = FetchDescriptor<TaskItem>(predicate: #Predicate {
            $0.isClassified && !$0.isUrgent && !$0.isCompleted && $0.trashedAt == nil && $0.dueDate != nil
        })
        for t in (try? context.fetch(d)) ?? [] { applyUrgencyRule(to: t) }
        save()
    }

    // MARK: Change propagation

    /// Call after any edit made directly on a task's properties (e.g. by the editor).
    func didChange(_ task: TaskItem) {
        task.touch()
        save()
        reminders.scheduleRefresh()
        search.index(task)
    }

    func save() {
        do { try context.save() } catch { ErrorCenter.shared.report(error, context: "Saving task") }
    }

    private func log(_ kind: ActivityKind, _ task: TaskItem, _ summary: String? = nil) {
        context.insert(ActivityEvent(kind: kind, entityID: task.id, entityKind: .task, projectID: task.project?.id,
                                     summary: summary ?? "\(kind.rawValue.capitalized): \(task.title)"))
    }
}

@MainActor
struct TagService {
    let context: ModelContext

    func allTags() -> [Tag] {
        (try? context.fetch(FetchDescriptor<Tag>(sortBy: [SortDescriptor(\.name)]))) ?? []
    }

    /// Tag names are unique case-insensitively.
    func findOrCreate(name: String) -> Tag {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let existing = allTags().first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) { return existing }
        // Deterministic color per name (String.hashValue is randomized per launch).
        let seed = trimmed.lowercased().unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
        let swatch = Theme.swatches[seed % Theme.swatches.count].hex
        let tag = Tag(name: trimmed, colorHex: swatch)
        context.insert(tag)
        return tag
    }
}
