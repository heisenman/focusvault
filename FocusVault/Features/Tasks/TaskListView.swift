import SwiftUI
import SwiftData
import FocusVaultCore

/// What a task list shows. All lists read the same underlying `TaskItem` records.
enum TaskFilter: Hashable {
    case smart(SmartList)
    case quadrant(Quadrant, projectID: UUID?)
    case project(UUID)
    case tag(UUID)
    case archived
    case trash

    @MainActor
    func matches(_ t: TaskItem) -> Bool {
        switch self {
        case .smart(let list):
            return list.contains(t, effectiveDue: t.effectiveDue, now: .now, calendar: .current)
        case .quadrant(let q, let pid):
            return t.quadrant == q && t.trashedAt == nil && t.archivedAt == nil && (pid == nil || t.project?.id == pid)
        case .project(let id):
            return t.project?.id == id && t.trashedAt == nil && t.archivedAt == nil
        case .tag(let id):
            return t.tags.contains { $0.id == id } && t.trashedAt == nil && t.archivedAt == nil
        case .archived:
            return t.archivedAt != nil && t.trashedAt == nil
        case .trash:
            return t.trashedAt != nil
        }
    }

    /// Lists where new tasks can be added inline and manual order is meaningful.
    var supportsInlineAdd: Bool {
        switch self {
        case .quadrant, .project, .tag: true
        case .smart(let l): l == .inbox || l == .today || l == .all
        case .archived, .trash: false
        }
    }

    var showsCompletedSection: Bool {
        switch self {
        case .smart(let l): l != .completed
        case .archived, .trash: false
        default: true
        }
    }
}

struct QuadrantListView: View {
    let quadrant: Quadrant
    var project: Project?
    var body: some View { TaskListView(filter: .quadrant(quadrant, projectID: project?.id), title: quadrant.title) }
}

struct TaskListView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(SettingsStore.self) private var settings
    let filter: TaskFilter
    var title: String? = nil

    @Query(filter: #Predicate<TaskItem> { $0.parent == nil }, sort: \TaskItem.sortKey) private var allTasks: [TaskItem]
    @Query(sort: \Tag.name) private var tags: [Tag]
    @Query private var projects: [Project]

    @State private var newTitle = ""
    @State private var showCompleted = false
    @State private var selection = Set<UUID>()
    @State private var isSelecting = false
    @State private var localQuery = ""
    @State private var confirmEmptyTrash = false
    @FocusState private var addFocused: Bool

    var body: some View {
        let items = filtered
        let open = filter.showsCompletedSection ? items.filter { !$0.isCompleted } : items
        let done = filter.showsCompletedSection ? items.filter(\.isCompleted) : []
        List(selection: isSelecting ? $selection : nil) {
            if filter.supportsInlineAdd && !isSelecting { addRow }
            if items.isEmpty && localQuery.isEmpty {
                emptyState.listRowBackground(Color.clear)
            }
            ForEach(sections(open), id: \.title) { section in
                Section {
                    ForEach(section.tasks) { task in row(task) }
                        .onMove(perform: canReorder && section.isReorderable ? { from, to in
                            env.tasks.reorder(section.tasks, from: from, to: to)
                        } : nil)
                } header: {
                    if !section.title.isEmpty { SectionTitle(title: section.title, count: section.tasks.count) }
                }
            }
            if !done.isEmpty {
                Section {
                    if showCompleted { ForEach(done) { task in row(task) } }
                } header: {
                    Button {
                        withAnimation(.snappy) { showCompleted.toggle() }
                    } label: {
                        HStack {
                            SectionTitle(title: "Completed", count: done.count)
                            Image(systemName: "chevron.right")
                                .rotationEffect(.degrees(showCompleted ? 90 : 0))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .frame(minHeight: Metrics.minTouch)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showCompleted ? "Hide completed tasks" : "Show \(done.count) completed tasks")
                }
            }
        }
        .listStyle(.insetGrouped)
        // Multi-selection in a List requires edit mode on iOS.
        .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
        .scrollContentBackground(.hidden)
        .screenBackground()
        .searchable(text: $localQuery, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Filter")
        .navigationTitle(resolvedTitle)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { if isSelecting { bulkBar } }
        .animation(.snappy, value: items.map(\.id))
        .confirmationDialog("Delete all tasks in Trash permanently?", isPresented: $confirmEmptyTrash, titleVisibility: .visible) {
            Button("Delete Permanently", role: .destructive) {
                for t in items { env.tasks.deletePermanently(t) }
            }
        } message: { Text("This can't be undone.") }
    }

    // MARK: Data

    private var filtered: [TaskItem] {
        var list = allTasks.filter(filter.matches)
        if !localQuery.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(localQuery) || $0.details.localizedCaseInsensitiveContains(localQuery) }
        }
        let sort = settings.settings.taskSort
        if sort != .manual { list.sort(by: sort.areInIncreasingOrder) }
        return list
    }

    private var canReorder: Bool {
        settings.settings.taskSort == .manual && localQuery.isEmpty && !isSelecting
    }

    private struct ListSection { var title: String; var tasks: [TaskItem]; var isReorderable: Bool }

    /// Date-oriented lists are grouped; quadrant/project lists are one reorderable section.
    private func sections(_ open: [TaskItem]) -> [ListSection] {
        let cal = Calendar.current
        switch filter {
        case .smart(.today):
            let overdue = open.filter(\.isOverdue)
            let today = open.filter { !$0.isOverdue }
            return [ListSection(title: "Overdue", tasks: overdue, isReorderable: false),
                    ListSection(title: "Today", tasks: today, isReorderable: true)].filter { !$0.tasks.isEmpty }
        case .smart(.upcoming):
            let groups = Dictionary(grouping: open) { cal.startOfDay(for: $0.dueDate ?? .now) }
            return groups.keys.sorted().map { day in
                ListSection(title: DueLabel.format(day, hasTime: false) + day.formatted(.dateTime.weekday(.wide)).prefixed(" · "),
                            tasks: groups[day]!.sorted { ($0.dueDate ?? .now) < ($1.dueDate ?? .now) }, isReorderable: false)
            }
        case .smart(.all):
            return Quadrant.allCases.map { q in
                ListSection(title: q.title, tasks: open.filter { $0.quadrant == q }, isReorderable: true)
            }.filter { !$0.tasks.isEmpty } + [ListSection(title: "Inbox", tasks: open.filter { !$0.isClassified }, isReorderable: true)].filter { !$0.tasks.isEmpty }
        default:
            return [ListSection(title: "", tasks: open, isReorderable: true)]
        }
    }

    private var resolvedTitle: String {
        if let title { return title }
        switch filter {
        case .smart(let l): return l.title
        case .quadrant(let q, _): return q.title
        case .project(let id): return projects.first { $0.id == id }?.name ?? "Project"
        case .tag(let id): return "#" + (tags.first { $0.id == id }?.name ?? "Tag")
        case .archived: return "Archive"
        case .trash: return "Trash"
        }
    }

    // MARK: Rows

    @ViewBuilder private func row(_ task: TaskItem) -> some View {
        NavigationLink(value: task) {
            TaskRow(task: task, showQuadrant: showsQuadrantChip)
        }
        .tag(task.id)
        .listRowBackground(Theme.surfaceRaised)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if filter != .trash {
                Button { withAnimation { env.tasks.toggleComplete(task) } } label: {
                    Label(task.isCompleted ? "Reopen" : "Complete", systemImage: task.isCompleted ? "arrow.uturn.backward" : "checkmark")
                }
                .tint(Theme.success)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: filter != .trash) {
            switch filter {
            case .trash:
                Button(role: .destructive) { env.tasks.deletePermanently(task) } label: { Label("Delete", systemImage: "trash.slash") }
                Button { env.tasks.restore(task) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }.tint(Theme.accent)
            case .archived:
                Button { env.tasks.unarchive(task) } label: { Label("Unarchive", systemImage: "tray.and.arrow.up") }.tint(Theme.accent)
                Button(role: .destructive) { env.tasks.trash(task) } label: { Label("Trash", systemImage: "trash") }
            default:
                Button(role: .destructive) { withAnimation { env.tasks.trash(task) } } label: { Label("Trash", systemImage: "trash") }
                Button { env.tasks.archive(task) } label: { Label("Archive", systemImage: "archivebox") }.tint(Theme.textSecondary)
            }
        }
        .contextMenu {
            if filter == .trash {
                Button { env.tasks.restore(task) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                Button(role: .destructive) { env.tasks.deletePermanently(task) } label: { Label("Delete Permanently", systemImage: "trash.slash") }
            } else {
                TaskContextMenu(task: task)
            }
        }
        .draggable(TaskDragPayload.make(task))
    }

    private var showsQuadrantChip: Bool {
        if case .quadrant = filter { return false }
        return true
    }

    private var addRow: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "plus").foregroundStyle(Theme.accent).frame(width: 24)
            TextField(addPlaceholder, text: $newTitle)
                .focused($addFocused)
                .submitLabel(.done)
                .onSubmit(addTask)
                .accessibilityIdentifier("inlineAddField")
        }
        .frame(minHeight: Metrics.minTouch)
        .listRowBackground(Theme.surfaceRaised)
    }

    private var addPlaceholder: String {
        switch filter {
        case .quadrant(let q, _): "Add to \(q.title)"
        case .smart(.inbox): "Capture to Inbox"
        default: "Add a task"
        }
    }

    private func addTask() {
        let text = newTitle.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        var quadrant: Quadrant?
        var project: Project?
        var due: Date?
        switch filter {
        case .quadrant(let q, let pid): quadrant = q; project = projects.first { $0.id == pid }
        case .project(let id): project = projects.first { $0.id == id }
        case .smart(.today): due = Calendar.current.startOfDay(for: .now)
        default: break
        }
        if let task = env.tasks.quickCapture(text, defaultQuadrant: quadrant, project: project) {
            if case .tag(let id) = filter, let tag = tags.first(where: { $0.id == id }), !task.tags.contains(tag) { task.tags.append(tag) }
            if let due, task.dueDate == nil { task.dueDate = due }
            env.tasks.didChange(task)
        }
        newTitle = ""
        addFocused = true
    }

    @ViewBuilder private var emptyState: some View {
        switch filter {
        case .smart(.inbox):
            ContentUnavailableView("Inbox Zero", systemImage: "tray", description: Text("Quick-captured tasks without a quadrant land here."))
        case .smart(.today):
            ContentUnavailableView("Nothing Due Today", systemImage: "sun.max", description: Text("Tasks due today and overdue tasks appear here."))
        case .smart(.overdue):
            ContentUnavailableView("Nothing Overdue", systemImage: "checkmark.seal", description: Text("You're all caught up."))
        case .trash:
            ContentUnavailableView("Trash Is Empty", systemImage: "trash", description: Text("Deleted tasks stay here until you remove them permanently."))
        case .archived:
            ContentUnavailableView("No Archived Tasks", systemImage: "archivebox")
        case .quadrant(let q, _):
            ContentUnavailableView("No Tasks", systemImage: q.systemImage, description: Text(q.subtitle))
        default:
            ContentUnavailableView("No Tasks", systemImage: "checklist")
        }
    }

    // MARK: Toolbar & bulk

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if filter == .trash {
                Button("Empty", role: .destructive) { confirmEmptyTrash = true }.disabled(filtered.isEmpty)
            } else {
                Menu {
                    Picker("Sort", selection: Binding(get: { settings.settings.taskSort }, set: { settings.settings.taskSort = $0 })) {
                        ForEach(TaskSort.allCases) { s in Text(s.title).tag(s) }
                    }
                    Button { withAnimation { isSelecting.toggle(); selection = [] } } label: {
                        Label(isSelecting ? "Done Selecting" : "Select Tasks", systemImage: "checkmark.circle")
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle").frame(minWidth: Metrics.minTouch, minHeight: Metrics.minTouch)
                }
                .accessibilityLabel("Sort and select")
            }
        }
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") { withAnimation { isSelecting = false; selection = [] } }
            }
        }
    }

    private var bulkBar: some View {
        let chosen = filtered.filter { selection.contains($0.id) }
        return HStack(spacing: Spacing.l) {
            Button { env.tasks.bulk(chosen) { env.tasks.complete($0) }; selection = [] } label: { Label("Complete", systemImage: "checkmark.circle") }
            Menu {
                ForEach(Quadrant.allCases) { q in
                    Button(q.title) { env.tasks.bulk(chosen) { env.tasks.move($0, to: q) }; selection = [] }
                }
            } label: { Label("Move", systemImage: "square.grid.2x2") }
            Button { env.tasks.bulk(chosen) { env.tasks.archive($0) }; selection = [] } label: { Label("Archive", systemImage: "archivebox") }
            Button(role: .destructive) { env.tasks.bulk(chosen) { env.tasks.trash($0) }; selection = [] } label: { Label("Trash", systemImage: "trash") }
        }
        .labelStyle(.iconOnly)
        .font(.title3)
        .disabled(chosen.isEmpty)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(.bar)
        .overlay(alignment: .top) { Text("\(chosen.count) selected").font(.caption).foregroundStyle(Theme.textSecondary).offset(y: -18) }
    }
}

private extension String {
    func prefixed(_ p: String) -> String { isEmpty ? "" : p + self }
}
