import SwiftUI
import SwiftData
import FocusVaultCore

struct TasksHomeView: View {
    @Environment(AppEnvironment.self) private var env
    @Query(filter: #Predicate<TaskItem> { $0.parent == nil }) private var tasks: [TaskItem]
    @Query(sort: \Tag.name) private var tags: [Tag]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(SmartList.allCases) { list in
                        NavigationLink(value: TaskFilter.smart(list)) {
                            row(list.title, list.systemImage, count(list), tint: tint(list))
                        }
                        .accessibilityIdentifier("smartList-\(list.rawValue)")
                    }
                }
                .listRowBackground(Theme.surfaceRaised)

                Section {
                    NavigationLink { CalendarView() } label: { row("Calendar", "calendar", nil, tint: Theme.accent) }
                }
                .listRowBackground(Theme.surfaceRaised)

                if !tags.isEmpty {
                    Section {
                        ForEach(tags) { tag in
                            NavigationLink(value: TaskFilter.tag(tag.id)) {
                                row("#" + tag.name, "number", tag.tasks.filter { !$0.isCompleted && $0.trashedAt == nil && $0.archivedAt == nil && $0.parent == nil }.count,
                                    tint: Color(hexString: tag.colorHex) ?? Theme.textSecondary)
                            }
                            .swipeActions {
                                Button(role: .destructive) { env.context.delete(tag); try? env.context.save() } label: { Label("Delete Tag", systemImage: "trash") }
                            }
                        }
                    } header: { SectionTitle(title: "Tags") }
                    .listRowBackground(Theme.surfaceRaised)
                }

                Section {
                    NavigationLink(value: TaskFilter.archived) {
                        row("Archive", "archivebox", tasks.filter { $0.archivedAt != nil && $0.trashedAt == nil }.count, tint: Theme.textSecondary)
                    }
                    NavigationLink(value: TaskFilter.trash) {
                        row("Trash", "trash", tasks.filter { $0.trashedAt != nil }.count, tint: Theme.textSecondary)
                    }
                }
                .listRowBackground(Theme.surfaceRaised)
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle("Tasks")
            .toolbar { GlobalToolbar() }
            .navigationDestination(for: TaskFilter.self) { f in TaskListView(filter: f) }
            .navigationDestination(for: TaskItem.self) { t in TaskDetailView(task: t) }
        }
    }

    private func count(_ list: SmartList) -> Int? {
        guard list != .completed else { return nil }
        return tasks.filter { list.contains($0, effectiveDue: $0.effectiveDue, now: .now, calendar: .current) }.count
    }

    private func tint(_ list: SmartList) -> Color {
        switch list {
        case .overdue: Theme.danger
        case .today: Theme.warning
        case .completed: Theme.success
        default: Theme.accent
        }
    }

    private func row(_ title: String, _ icon: String, _ count: Int?, tint: Color) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 28)
            Text(title).foregroundStyle(Theme.textPrimary)
            Spacer()
            if let count, count > 0 {
                Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(minHeight: Metrics.minTouch)
        .accessibilityElement(children: .combine)
    }
}
