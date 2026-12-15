import SwiftUI
import FocusVaultCore

/// Drag payload for tasks. Plain strings keep drag-and-drop working without a custom UTType.
enum TaskDragPayload {
    static let prefix = "focusvault-task:"
    static func make(_ task: TaskItem) -> String { prefix + task.id.uuidString }
    static func parse(_ s: String) -> UUID? {
        guard s.hasPrefix(prefix) else { return nil }
        return UUID(uuidString: String(s.dropFirst(prefix.count)))
    }
}

/// Full-size task row used in lists.
struct TaskRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(SettingsStore.self) private var settings
    let task: TaskItem
    var showQuadrant = false

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.xs) {
            CompletionButton(isCompleted: task.isCompleted, tint: tint) {
                withAnimation(.snappy) { env.tasks.toggleComplete(task) }
            }
            .padding(.top, -10)
            .padding(.leading, -10)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(task.title.isEmpty ? "Untitled" : task.title)
                        .font(Typo.rowTitle)
                        .foregroundStyle(task.isCompleted ? Theme.textSecondary : Theme.textPrimary)
                        .strikethrough(task.isCompleted, color: Theme.textTertiary)
                        .lineLimit(3)
                    Spacer(minLength: 0)
                    PriorityIndicator(priority: task.priority)
                }
                meta
            }
        }
        .padding(.vertical, Spacing.xxs)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(accessibilitySummary)
    }

    private var tint: Color { task.quadrant.map(settings.quadrantColor) ?? Theme.accent }

    @ViewBuilder private var meta: some View {
        let hasMeta = task.dueDate != nil || task.project != nil || !task.tags.isEmpty || task.progress != nil
            || task.recurrenceData != nil || !task.reminders.isEmpty || showQuadrant
        if hasMeta {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) { metaItems }
                VStack(alignment: .leading, spacing: Spacing.xs) { metaItems }
            }
        }
    }

    @ViewBuilder private var metaItems: some View {
        if showQuadrant, let q = task.quadrant {
            Chip(text: q.title, systemImage: q.systemImage, tint: settings.quadrantColor(q))
        } else if showQuadrant {
            Chip(text: "Inbox", systemImage: "tray", tint: Theme.textSecondary)
        }
        if let due = task.dueDate {
            DueLabel(date: due, hasTime: task.hasDueTime, isCompleted: task.isCompleted)
        }
        if let p = task.progress {
            Label("\(Int((p * 100).rounded()))%", systemImage: "checklist").font(.caption).foregroundStyle(Theme.textSecondary)
        }
        if task.recurrenceData != nil {
            Image(systemName: "repeat").font(.caption).foregroundStyle(Theme.textSecondary).accessibilityLabel("Repeats")
        }
        if !task.reminders.isEmpty {
            Image(systemName: "bell").font(.caption).foregroundStyle(Theme.textSecondary).accessibilityLabel("Has reminders")
        }
        if let project = task.project {
            Chip(text: project.name, systemImage: project.icon, tint: Color(hexString: project.colorHex) ?? Theme.accent)
        }
        ForEach(task.tags.prefix(3)) { tag in
            Chip(text: "#" + tag.name, tint: Color(hexString: tag.colorHex) ?? Theme.textSecondary)
        }
    }

    private var accessibilitySummary: String {
        var parts: [String] = []
        if let q = task.quadrant { parts.append(q.title) } else { parts.append("Inbox") }
        if task.priority > 0 { parts.append(PriorityLevel(rawValue: task.priority)?.title ?? "") }
        if let p = task.progress { parts.append("\(Int(p * 100)) percent of subtasks done") }
        return parts.joined(separator: ", ")
    }
}

/// Shared context-menu actions: the accessible alternative to drag-and-drop.
struct TaskContextMenu: View {
    @Environment(AppEnvironment.self) private var env
    let task: TaskItem

    var body: some View {
        Button { env.router.presentedTask = task } label: { Label("Open", systemImage: "arrow.up.forward.square") }
        Button { env.tasks.toggleComplete(task) } label: {
            Label(task.isCompleted ? "Reopen" : "Complete", systemImage: task.isCompleted ? "arrow.uturn.backward" : "checkmark.circle")
        }
        Menu {
            ForEach(Quadrant.allCases) { q in
                Button { withAnimation(.snappy) { env.tasks.move(task, to: q) } } label: {
                    Label("\(q.title) (\(q.subtitle))", systemImage: q.systemImage)
                }
                .disabled(task.quadrant == q)
            }
            if task.isClassified {
                Button { env.tasks.sendToInbox(task) } label: { Label("Inbox", systemImage: "tray") }
            }
        } label: { Label("Move To", systemImage: "square.grid.2x2") }
        Button { env.tasks.duplicate(task) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        Button { env.tasks.archive(task) } label: { Label("Archive", systemImage: "archivebox") }
        Button(role: .destructive) { env.tasks.trash(task) } label: { Label("Move to Trash", systemImage: "trash") }
    }
}
