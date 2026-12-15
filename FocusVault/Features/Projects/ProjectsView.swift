import SwiftUI
import SwiftData
import FocusVaultCore

@MainActor
struct ProjectService {
    let env: AppEnvironment

    @discardableResult
    func create(name: String, icon: String = "folder", colorHex: String = "#3D5A80") -> Project {
        let existing = (try? env.context.fetch(FetchDescriptor<Project>(sortBy: [SortDescriptor(\.sortKey)]))) ?? []
        let p = Project(name: name.trimmingCharacters(in: .whitespaces), icon: icon, colorHex: colorHex,
                        sortKey: Ordering.keyForAppend(after: existing.last?.sortKey))
        env.context.insert(p)
        env.context.insert(ActivityEvent(kind: .created, entityID: p.id, entityKind: .project, projectID: p.id, summary: "Project created"))
        save(p)
        return p
    }

    func save(_ p: Project) {
        p.updatedAt = Date()
        do { try env.context.save() } catch { ErrorCenter.shared.report(error, context: "Saving project") }
        env.search.index(p)
    }

    func archive(_ p: Project) { p.archivedAt = Date(); save(p) }
    func unarchive(_ p: Project) { p.archivedAt = nil; save(p) }
    func trash(_ p: Project) { p.trashedAt = Date(); save(p) }
    func restore(_ p: Project) { p.trashedAt = nil; p.archivedAt = nil; save(p) }

    /// Deleting a project keeps its tasks and pages (they lose the project association).
    func deletePermanently(_ p: Project) {
        env.search.remove(id: p.id)
        env.context.delete(p)
        try? env.context.save()
    }

    func reorder(_ list: [Project], from: IndexSet, to: Int) {
        var items = list
        items.move(fromOffsets: from, toOffset: to)
        for (p, key) in zip(items, Ordering.rebalanced(count: items.count)) { p.sortKey = key }
        try? env.context.save()
    }
}

struct ProjectsView: View {
    @Environment(AppEnvironment.self) private var env
    @Query(filter: #Predicate<Project> { $0.trashedAt == nil }, sort: \Project.sortKey) private var projects: [Project]
    @State private var showArchived = false

    var body: some View {
        NavigationStack {
            let active = projects.filter { $0.archivedAt == nil }
            let archived = projects.filter { $0.archivedAt != nil }
            List {
                if projects.isEmpty {
                    ContentUnavailableView {
                        Label("No Projects", systemImage: "folder")
                    } description: {
                        Text("Projects group tasks, milestones and pages.")
                    } actions: {
                        Button("New Project") { env.router.quickAdd = .project }.buttonStyle(.borderedProminent)
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    ForEach(active) { p in
                        NavigationLink(value: p) { ProjectRow(project: p) }
                            .contextMenu {
                                Button { ProjectService(env: env).archive(p) } label: { Label("Archive", systemImage: "archivebox") }
                                Button(role: .destructive) { ProjectService(env: env).trash(p) } label: { Label("Move to Trash", systemImage: "trash") }
                            }
                    }
                    .onMove { ProjectService(env: env).reorder(active, from: $0, to: $1) }
                }
                .listRowBackground(Theme.surfaceRaised)
                if !archived.isEmpty {
                    Section {
                        DisclosureGroup("Archived (\(archived.count))", isExpanded: $showArchived) {
                            ForEach(archived) { p in
                                NavigationLink(value: p) { ProjectRow(project: p) }
                                    .swipeActions { Button("Unarchive") { ProjectService(env: env).unarchive(p) }.tint(Theme.accent) }
                            }
                        }
                    }
                    .listRowBackground(Theme.surfaceRaised)
                }
                ProjectTrashSection()
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle("Projects")
            .toolbar { GlobalToolbar() }
            .navigationDestination(for: Project.self) { ProjectDetailView(project: $0) }
            .navigationDestination(for: TaskItem.self) { TaskDetailView(task: $0) }
            .navigationDestination(for: Quadrant.self) { q in QuadrantListView(quadrant: q) }
            .navigationDestination(for: SmartList.self) { l in TaskListView(filter: .smart(l)) }
        }
    }
}

private struct ProjectTrashSection: View {
    @Environment(AppEnvironment.self) private var env
    @Query(filter: #Predicate<Project> { $0.trashedAt != nil }) private var trashed: [Project]
    var body: some View {
        if !trashed.isEmpty {
            Section("Trash") {
                ForEach(trashed) { p in
                    Text(p.name).foregroundStyle(Theme.textSecondary)
                        .swipeActions {
                            Button(role: .destructive) { ProjectService(env: env).deletePermanently(p) } label: { Label("Delete", systemImage: "trash.slash") }
                            Button { ProjectService(env: env).restore(p) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }.tint(Theme.accent)
                        }
                }
            }
            .listRowBackground(Theme.surfaceRaised)
        }
    }
}

struct ProjectRow: View {
    let project: Project
    var body: some View {
        let color = Color(hexString: project.colorHex) ?? Theme.accent
        let open = project.liveTasks.filter { !$0.isCompleted && $0.archivedAt == nil }
        let next = open.compactMap(\.dueDate).min()
        HStack(spacing: Spacing.m) {
            ZStack {
                ProgressRing(fraction: project.progress ?? 0, tint: color, lineWidth: 3).frame(width: 36, height: 36)
                Image(systemName: project.icon).font(.footnote).foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name).font(.body.weight(.medium)).foregroundStyle(Theme.textPrimary)
                HStack(spacing: Spacing.s) {
                    Text("\(open.count) open").font(.caption).foregroundStyle(Theme.textSecondary)
                    if let next { DueLabel(date: next, hasTime: false, isCompleted: false) }
                }
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

struct ProjectDetailView: View {
    @Environment(AppEnvironment.self) private var env
    @Bindable var project: Project
    @State private var tab: DetailTab = .overview
    @State private var newMilestone = ""
    @State private var editing = false

    enum DetailTab: String, CaseIterable, Identifiable {
        case overview, tasks, matrix
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $tab) {
                ForEach(DetailTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            switch tab {
            case .overview: overview
            case .tasks: TaskListView(filter: .project(project.id), title: project.name)
            case .matrix: MatrixView(project: project)
            }
        }
        .screenBackground()
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = true } label: { Image(systemName: "pencil.circle").frame(minWidth: Metrics.minTouch, minHeight: Metrics.minTouch) }
                    .accessibilityLabel("Edit project")
            }
        }
        .sheet(isPresented: $editing) { ProjectEditSheet(project: project) }
    }

    private var overview: some View {
        let color = Color(hexString: project.colorHex) ?? Theme.accent
        let tasks = project.liveTasks.filter { $0.archivedAt == nil }
        let open = tasks.filter { !$0.isCompleted }
        let overdue = open.filter(\.isOverdue)
        let upcoming = open.filter { $0.dueDate != nil }.sorted { $0.dueDate! < $1.dueDate! }.prefix(5)
        return List {
            Section {
                HStack(spacing: Spacing.l) {
                    ZStack {
                        ProgressRing(fraction: project.progress ?? 0, tint: color, lineWidth: 6).frame(width: 64, height: 64)
                        Text("\(Int(((project.progress ?? 0) * 100).rounded()))%").font(.callout.weight(.semibold).monospacedDigit())
                    }
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        stat("Open", open.count, Theme.textPrimary)
                        stat("Done", tasks.count - open.count, Theme.success)
                        stat("Overdue", overdue.count, overdue.isEmpty ? Theme.textSecondary : Theme.danger)
                    }
                }
                .padding(.vertical, Spacing.s)
                if !project.details.isEmpty { Text(project.details).font(.callout).foregroundStyle(Theme.textSecondary) }
                if let target = project.targetDate {
                    Label("Target: \(target.formatted(date: .abbreviated, time: .omitted))", systemImage: "flag.checkered").font(.callout)
                }
            }
            Section {
                HStack(spacing: Spacing.s) {
                    ForEach(Quadrant.allCases) { q in
                        let n = open.filter { $0.quadrant == q }.count
                        VStack(spacing: 2) {
                            Text("\(n)").font(.headline.monospacedDigit()).foregroundStyle(env.settings.quadrantColor(q))
                            Text(q.shortLabel).font(.caption2).foregroundStyle(Theme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(q.title): \(n)")
                    }
                }
            } header: { Text("Quadrants") }
            Section("Upcoming Deadlines") {
                if upcoming.isEmpty { Text("No dated tasks").foregroundStyle(Theme.textSecondary) }
                ForEach(Array(upcoming)) { t in NavigationLink(value: t) { TaskRow(task: t, showQuadrant: true) } }
            }
            Section("Milestones") {
                ForEach(project.orderedMilestones) { m in MilestoneRow(milestone: m) }
                    .onDelete { idx in
                        let ms = project.orderedMilestones
                        for i in idx { env.context.delete(ms[i]) }
                        try? env.context.save()
                    }
                HStack {
                    Image(systemName: "plus").foregroundStyle(Theme.accent)
                    TextField("Add milestone", text: $newMilestone).onSubmit {
                        let t = newMilestone.trimmingCharacters(in: .whitespaces)
                        guard !t.isEmpty else { return }
                        project.milestones.append(Milestone(title: t, sortKey: Ordering.keyForAppend(after: project.milestones.map(\.sortKey).max())))
                        newMilestone = ""
                        try? env.context.save()
                    }
                }
            }
            ProjectActivitySection(projectID: project.id)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func stat(_ label: String, _ n: Int, _ color: Color) -> some View {
        HStack(spacing: Spacing.s) {
            Text("\(n)").font(.callout.weight(.semibold).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.callout).foregroundStyle(Theme.textSecondary)
        }
    }
}

struct MilestoneRow: View {
    @Environment(AppEnvironment.self) private var env
    @Bindable var milestone: Milestone
    var body: some View {
        HStack {
            Button { milestone.isDone.toggle(); try? env.context.save() } label: {
                Image(systemName: milestone.isDone ? "flag.fill" : "flag").foregroundStyle(milestone.isDone ? Theme.success : Theme.textSecondary)
                    .frame(width: 32, height: Metrics.minTouch)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(milestone.isDone ? "Milestone reached" : "Milestone not reached")
            TextField("Milestone", text: $milestone.title).strikethrough(milestone.isDone)
            DatePicker("Due", selection: Binding(get: { milestone.dueDate ?? .now }, set: { milestone.dueDate = $0; try? env.context.save() }),
                       displayedComponents: .date)
                .labelsHidden()
        }
    }
}

private struct ProjectActivitySection: View {
    let projectID: UUID
    @Query private var events: [ActivityEvent]

    init(projectID: UUID) {
        self.projectID = projectID
        var d = FetchDescriptor<ActivityEvent>(predicate: #Predicate { $0.projectID == projectID },
                                               sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 15
        _events = Query(d)
    }

    var body: some View {
        Section("Recent Activity") {
            if events.isEmpty { Text("No activity yet").foregroundStyle(Theme.textSecondary) }
            ForEach(events) { e in
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.summary).font(.callout).lineLimit(2)
                    Text(e.date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }
}

struct ProjectEditSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Bindable var project: Project

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $project.name)
                TextField("Description", text: $project.details, axis: .vertical).lineLimit(2...6)
                OptionalDateRow(title: "Start", date: $project.startDate, includesTime: .constant(false), icon: "play.circle", allowsTime: false)
                OptionalDateRow(title: "Target", date: $project.targetDate, includesTime: .constant(false), icon: "flag.checkered", allowsTime: false)
                Section("Color") { SwatchPicker(selection: $project.colorHex) }
            }
            .navigationTitle("Edit Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { ProjectService(env: env).save(project); dismiss() }
                }
            }
        }
    }
}
