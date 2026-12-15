import SwiftUI
import SwiftData
import FocusVaultCore

/// Matrix tab root.
struct MatrixScreen: View {
    @Environment(AppEnvironment.self) private var env
    @State private var projectFilter: Project?
    @Query(filter: #Predicate<Project> { $0.trashedAt == nil && $0.archivedAt == nil }, sort: \Project.sortKey)
    private var projects: [Project]

    var body: some View {
        NavigationStack {
            MatrixView(project: projectFilter)
                .navigationTitle(projectFilter?.name ?? "Matrix")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    GlobalToolbar()
                    ToolbarItem(placement: .principal) { projectMenu }
                }
                .navigationDestination(for: Quadrant.self) { q in QuadrantListView(quadrant: q, project: projectFilter) }
                .navigationDestination(for: TaskItem.self) { t in TaskDetailView(task: t) }
                .navigationDestination(for: SmartList.self) { l in TaskListView(filter: .smart(l)) }
        }
    }

    private var projectMenu: some View {
        Menu {
            Button { projectFilter = nil } label: {
                Label("All Tasks", systemImage: projectFilter == nil ? "checkmark" : "square.grid.2x2")
            }
            if !projects.isEmpty {
                Section("Projects") {
                    ForEach(projects) { p in
                        Button { projectFilter = p } label: {
                            Label(p.name, systemImage: projectFilter?.id == p.id ? "checkmark" : p.icon)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(projectFilter?.name ?? "Matrix").font(.headline).foregroundStyle(Theme.textPrimary)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            }
            .frame(minHeight: Metrics.minTouch)
        }
        .accessibilityLabel("Filter by project")
        .accessibilityValue(projectFilter?.name ?? "All tasks")
    }
}

/// Balanced 2×2 matrix. Shows as many task previews as fit; tapping a quadrant opens its full list.
struct MatrixView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(SettingsStore.self) private var settings
    var project: Project?

    @Query(filter: #Predicate<TaskItem> { $0.parent == nil && $0.trashedAt == nil && $0.archivedAt == nil },
           sort: \TaskItem.sortKey)
    private var tasks: [TaskItem]

    var body: some View {
        let visible = tasks.filter { project == nil || $0.project?.id == project?.id }
        let inboxCount = visible.filter { !$0.isClassified && !$0.isCompleted }.count
        VStack(spacing: Spacing.s) {
            if inboxCount > 0 {
                NavigationLink(value: SmartList.inbox) {
                    HStack {
                        Image(systemName: "tray.full").foregroundStyle(Theme.accent)
                        Text("\(inboxCount) unsorted in Inbox").font(.subheadline).foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Text("Sort").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.textTertiary)
                    }
                    .frame(minHeight: Metrics.minTouch)
                    .padding(.horizontal, Spacing.m)
                    .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("inboxBanner")
            }
            Grid(horizontalSpacing: Spacing.s, verticalSpacing: Spacing.s) {
                GridRow {
                    panel(.doFirst, visible)
                    panel(.schedule, visible)
                }
                GridRow {
                    panel(.delegate, visible)
                    panel(.eliminate, visible)
                }
            }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.s)
        .screenBackground()
    }

    private func panel(_ q: Quadrant, _ all: [TaskItem]) -> some View {
        let inQuadrant = all.filter { $0.quadrant == q }
        let open = inQuadrant.filter { !$0.isCompleted }
        let shown = settings.settings.showCompletedInMatrix ? open + inQuadrant.filter(\.isCompleted) : open
        return QuadrantPanel(quadrant: q, tasks: shown, openCount: open.count, doneCount: inQuadrant.count - open.count, project: project)
    }
}

struct QuadrantPanel: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(SettingsStore.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let quadrant: Quadrant
    let tasks: [TaskItem]
    let openCount: Int
    let doneCount: Int
    let project: Project?

    @State private var isDropTargeted = false
    @State private var showingAdd = false
    @State private var dropCount = 0
    @ScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 34
    @ScaledMetric(relativeTo: .headline) private var headerHeight: CGFloat = 44

    private var color: Color { settings.quadrantColor(quadrant) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            GeometryReader { geo in
                // Show every task that fits; if they don't all fit, keep the last slot for "+N more".
                let capacity = max(0, Int(geo.size.height / rowHeight))
                let rows = tasks.count <= capacity ? tasks : Array(tasks.prefix(max(0, capacity - 1)))
                VStack(alignment: .leading, spacing: 0) {
                    if tasks.isEmpty {
                        emptyState
                    } else {
                        ForEach(rows) { task in
                            CompactTaskRow(task: task, tint: color, height: rowHeight)
                        }
                        if rows.count < tasks.count {
                            NavigationLink(value: quadrant) {
                                Text("+\(tasks.count - rows.count) more")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(color)
                                    .frame(maxWidth: .infinity, minHeight: rowHeight * 0.8, alignment: .leading)
                                    .padding(.leading, Spacing.s)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                .fill(Theme.surfaceRaised)
            RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                .fill(color.opacity(isDropTargeted ? 0.18 : 0.06))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                .strokeBorder(isDropTargeted ? color : Theme.borderSubtle, lineWidth: isDropTargeted ? 2 : 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .scaleEffect(isDropTargeted && !reduceMotion ? 1.02 : 1)
        .animation(Motion.standard(reduceMotion: reduceMotion), value: isDropTargeted)
        .dropDestination(for: String.self) { items, _ in
            let ids = items.compactMap(TaskDragPayload.parse)
            guard !ids.isEmpty else { return false }
            withAnimation(Motion.standard(reduceMotion: reduceMotion)) {
                for id in ids { if let t = env.tasks.task(id: id) { env.tasks.move(t, to: quadrant) } }
            }
            dropCount += 1
            return true
        } isTargeted: { isDropTargeted = $0 }
        .sensoryFeedback(.impact(weight: .medium), trigger: dropCount)
        .sheet(isPresented: $showingAdd) {
            QuickAddSheet(kind: .task, presetQuadrant: quadrant, presetProject: project)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(quadrant.title), \(quadrant.subtitle), \(openCount) open tasks")
        .accessibilityIdentifier("quadrant-\(quadrant.rawValue)")
    }

    private var header: some View {
        HStack(spacing: Spacing.s) {
            NavigationLink(value: quadrant) {
                HStack(spacing: Spacing.s) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(quadrant.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                        Text(quadrant.subtitle).font(.caption2).foregroundStyle(Theme.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 0)
                    Text("\(openCount)")
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(color)
                        .contentTransition(.numericText())
                }
                .frame(minHeight: headerHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(quadrant.title), \(openCount) open, \(doneCount) completed")

            Button { showingAdd = true } label: {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: Metrics.minTouch, height: Metrics.minTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add task to \(quadrant.title)")
            .accessibilityIdentifier("addTo-\(quadrant.rawValue)")
        }
        .padding(.leading, Spacing.m)
        .padding(.trailing, Spacing.xxs)
    }

    private var emptyState: some View {
        Button { showingAdd = true } label: {
            Text("No tasks")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity, minHeight: Metrics.minTouch)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("No tasks. Add a task to \(quadrant.title)")
    }
}

/// Compact row inside a quadrant panel.
struct CompactTaskRow: View {
    @Environment(AppEnvironment.self) private var env
    let task: TaskItem
    let tint: Color
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.snappy) { env.tasks.toggleComplete(task) }
            } label: {
                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.subheadline)
                    .foregroundStyle(task.isCompleted ? tint : Theme.textTertiary)
                    .frame(width: 36, height: max(height, Metrics.minTouch))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.success, trigger: task.isCompleted) { old, new in !old && new }
            .accessibilityLabel(task.isCompleted ? "Reopen \(task.title)" : "Complete \(task.title)")

            Button { env.router.presentedTask = task } label: {
                HStack(spacing: Spacing.xs) {
                    Text(task.title.isEmpty ? "Untitled" : task.title)
                        .font(.subheadline)
                        .foregroundStyle(task.isCompleted ? Theme.textTertiary : Theme.textPrimary)
                        .strikethrough(task.isCompleted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if task.isOverdue {
                        Image(systemName: "exclamationmark.circle.fill").font(.caption2).foregroundStyle(Theme.danger)
                            .accessibilityLabel("Overdue")
                    } else if let due = task.dueDate, Calendar.current.isDateInToday(due) {
                        Text("Today").font(.caption2).foregroundStyle(Theme.accent)
                    }
                }
                .frame(height: height)
                .padding(.trailing, Spacing.m)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: height)
        .draggable(TaskDragPayload.make(task)) {
            Text(task.title).font(.subheadline).padding(Spacing.s)
                .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Radius.chip))
        }
        .contextMenu { TaskContextMenu(task: task) }
        .accessibilityElement(children: .contain)
    }
}

#Preview {
    let env = AppEnvironment.preview()
    return MatrixScreen()
        .environment(env).environment(env.settings).environment(env.router)
        .modelContainer(env.container)
}
