import SwiftUI
import SwiftData
import FocusVaultCore

/// Advanced task editor. Edits apply directly to the model and are saved with a short debounce,
/// so there is no Save button to forget.
struct TaskDetailView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Bindable var task: TaskItem

    @State private var saveTask: Task<Void, Never>?
    @State private var newSubtask = ""
    @State private var newChecklistItem = ""
    @State private var showTagPicker = false
    @State private var confirmDelete = false
    @FocusState private var focus: Field?
    @Query(filter: #Predicate<Project> { $0.trashedAt == nil && $0.archivedAt == nil }, sort: \Project.sortKey) private var projects: [Project]

    enum Field: Hashable { case title, details, notes, subtask, checklist }

    var body: some View {
        Form {
            headerSection
            classificationSection
            scheduleSection
            remindersSection
            subtasksSection
            checklistSection
            organizeSection
            notesSection
            infoSection
            actionsSection
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle(task.parent == nil ? "Task" : "Subtask")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { env.tasks.duplicate(task) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    if task.archivedAt == nil {
                        Button { env.tasks.archive(task); dismiss() } label: { Label("Archive", systemImage: "archivebox") }
                    }
                    Button(role: .destructive) { env.tasks.trash(task); dismiss() } label: { Label("Move to Trash", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle").frame(minWidth: Metrics.minTouch, minHeight: Metrics.minTouch) }
                .accessibilityLabel("More actions")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
        .onChange(of: task.title) { changed() }
        .onChange(of: task.details) { changed() }
        .onChange(of: task.notes) { changed() }
        .onChange(of: task.priority) { changed() }
        .onChange(of: task.dueDate) { env.tasks.applyUrgencyRule(to: task); changed() }
        .onChange(of: task.hasDueTime) { changed() }
        .onChange(of: task.startDate) { changed() }
        .onChange(of: task.estimatedMinutes) { changed() }
        .onChange(of: task.actualMinutes) { changed() }
        .onDisappear { saveTask?.cancel(); env.tasks.didChange(task) }
        .sheet(isPresented: $showTagPicker) { TagPickerView(task: task) }
        .confirmationDialog("Delete this task permanently?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Permanently", role: .destructive) { env.tasks.deletePermanently(task); dismiss() }
        } message: { Text("Subtasks, checklist items and reminders are deleted too. This can't be undone.") }
    }

    private func changed() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            env.tasks.didChange(task)
        }
    }

    private var tint: Color { task.quadrant.map(settings.quadrantColor) ?? Theme.accent }

    // MARK: Sections

    private var headerSection: some View {
        Section {
            HStack(alignment: .top, spacing: 0) {
                CompletionButton(isCompleted: task.isCompleted, tint: tint) {
                    withAnimation(.snappy) { env.tasks.toggleComplete(task) }
                }
                .padding(.leading, -12)
                TextField("Title", text: $task.title, axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .focused($focus, equals: .title)
                    .padding(.top, 10)
                    .accessibilityIdentifier("taskTitleField")
            }
            TextField("Description", text: $task.details, axis: .vertical)
                .lineLimit(2...8)
                .focused($focus, equals: .details)
                .foregroundStyle(Theme.textSecondary)
            if let parent = task.parent {
                Button { env.router.presentedTask = parent } label: {
                    Label("Subtask of \(parent.title)", systemImage: "arrow.turn.left.up").font(.footnote)
                }
            }
            if task.trashedAt != nil {
                InlineMessage(style: .warning, text: "This task is in the Trash.", actionTitle: "Restore") { env.tasks.restore(task) }
            } else if task.archivedAt != nil {
                InlineMessage(style: .info, text: "This task is archived.", actionTitle: "Unarchive") { env.tasks.unarchive(task) }
            }
        }
        .listRowBackground(Theme.surfaceRaised)
    }

    private var classificationSection: some View {
        Section {
            if task.parent == nil {
                QuadrantPicker(selection: Binding(
                    get: { task.quadrant },
                    set: { q in
                        withAnimation(.snappy) {
                            if let q { env.tasks.move(task, to: q) } else { env.tasks.sendToInbox(task) }
                        }
                    }), allowsInbox: true)
                .listRowInsets(EdgeInsets(top: Spacing.m, leading: Spacing.m, bottom: Spacing.m, trailing: Spacing.m))
                Toggle("Urgent", isOn: Binding(get: { task.isClassified && task.isUrgent }, set: { env.tasks.setUrgent(task, $0) }))
                Toggle("Important", isOn: Binding(get: { task.isClassified && task.isImportant }, set: { env.tasks.setImportant(task, $0) }))
                if task.urgencyAutoSetAt != nil {
                    Label("Marked urgent automatically because it's due soon.", systemImage: "wand.and.stars")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            } else {
                Text("Subtasks follow their parent's quadrant.").font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        } header: { Text("Priority Matrix") }
        .listRowBackground(Theme.surfaceRaised)
    }

    private var scheduleSection: some View {
        Section("Schedule") {
            OptionalDateRow(title: "Due", date: $task.dueDate, includesTime: $task.hasDueTime, icon: "calendar")
            OptionalDateRow(title: "Start", date: $task.startDate, includesTime: .constant(false), icon: "play.circle", allowsTime: false)
            if task.parent == nil {
                NavigationLink {
                    RecurrenceEditor(task: task)
                } label: {
                    HStack {
                        Label("Repeat", systemImage: "repeat")
                        Spacer()
                        Text(task.recurrence?.summary ?? "Never").foregroundStyle(Theme.textSecondary).lineLimit(1)
                    }
                }
                .disabled(task.dueDate == nil && task.startDate == nil)
                if task.recurrence != nil && task.dueDate == nil && task.startDate == nil {
                    Text("Set a due or start date for the repeat to take effect.").font(.footnote).foregroundStyle(Theme.warning)
                }
            }
            MinutesRow(title: "Estimate", minutes: $task.estimatedMinutes, icon: "hourglass")
            if task.isCompleted || task.actualMinutes != nil {
                MinutesRow(title: "Actual", minutes: $task.actualMinutes, icon: "stopwatch")
            }
        }
        .listRowBackground(Theme.surfaceRaised)
    }

    private var remindersSection: some View {
        Section {
            if env.reminders.isDenied {
                InlineMessage(style: .warning, text: "Notifications are turned off for FocusVault, so reminders won't appear.",
                              actionTitle: "Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            ForEach(task.reminders.sorted { $0.createdAt < $1.createdAt }) { r in
                HStack {
                    Label(r.label, systemImage: "bell")
                    Spacer()
                    if r.minutesBeforeDue != nil && task.dueDate == nil {
                        Text("Needs due date").font(.caption).foregroundStyle(Theme.warning)
                    }
                }
            }
            .onDelete { idx in
                let sorted = task.reminders.sorted { $0.createdAt < $1.createdAt }
                let removed = idx.map { sorted[$0] }
                env.reminders.cancel(removed)
                for r in removed { env.context.delete(r) }
                env.tasks.didChange(task)
            }
            ReminderAddMenu(task: task)
        } header: {
            Text("Reminders")
        } footer: {
            Text("Reminders are local notifications. iOS may delay them (for example in Focus or Low Power mode).")
        }
        .listRowBackground(Theme.surfaceRaised)
    }

    private var subtasksSection: some View {
        Section {
            ForEach(task.orderedSubtasks) { sub in
                HStack(spacing: 0) {
                    CompletionButton(isCompleted: sub.isCompleted, tint: tint) { env.tasks.toggleComplete(sub) }
                        .padding(.leading, -12)
                    NavigationLink(value: sub) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sub.title).strikethrough(sub.isCompleted).foregroundStyle(sub.isCompleted ? Theme.textSecondary : Theme.textPrimary)
                            HStack(spacing: Spacing.s) {
                                if let due = sub.dueDate { DueLabel(date: due, hasTime: sub.hasDueTime, isCompleted: sub.isCompleted) }
                                if !sub.subtasks.isEmpty { Text("\(sub.orderedSubtasks.count) subtasks").font(.caption).foregroundStyle(Theme.textSecondary) }
                            }
                        }
                    }
                }
            }
            .onMove { from, to in env.tasks.reorder(task.orderedSubtasks, from: from, to: to) }
            .onDelete { idx in
                let subs = task.orderedSubtasks
                for i in idx { env.tasks.trash(subs[i]) }
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(Theme.accent)
                TextField("Add subtask", text: $newSubtask)
                    .focused($focus, equals: .subtask)
                    .submitLabel(.next)
                    .onSubmit {
                        let t = newSubtask.trimmingCharacters(in: .whitespaces)
                        guard !t.isEmpty else { return }
                        env.tasks.create(title: t, parent: task)
                        newSubtask = ""
                        focus = .subtask
                    }
            }
        } header: {
            HStack {
                Text("Subtasks")
                Spacer()
                if let p = task.progress, !task.subtasks.isEmpty || !task.checklist.isEmpty {
                    ProgressRing(fraction: p, tint: tint).frame(width: 16, height: 16)
                    Text("\(Int((p * 100).rounded()))%").monospacedDigit()
                }
            }
        }
        .listRowBackground(Theme.surfaceRaised)
    }

    private var checklistSection: some View {
        Section("Checklist") {
            ForEach(task.orderedChecklist) { item in
                ChecklistRow(item: item, tint: tint) { env.tasks.didChange(task) }
            }
            .onMove { from, to in
                var items = task.orderedChecklist
                items.move(fromOffsets: from, toOffset: to)
                for (i, key) in Ordering.rebalanced(count: items.count).enumerated() { items[i].sortKey = key }
                env.tasks.didChange(task)
            }
            .onDelete { idx in
                let items = task.orderedChecklist
                for i in idx { env.context.delete(items[i]) }
                env.tasks.didChange(task)
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(Theme.accent)
                TextField("Add item", text: $newChecklistItem)
                    .focused($focus, equals: .checklist)
                    .submitLabel(.next)
                    .onSubmit {
                        let t = newChecklistItem.trimmingCharacters(in: .whitespaces)
                        guard !t.isEmpty else { return }
                        task.checklist.append(ChecklistItem(text: t, sortKey: Ordering.keyForAppend(after: task.orderedChecklist.last?.sortKey)))
                        newChecklistItem = ""
                        focus = .checklist
                        env.tasks.didChange(task)
                    }
            }
        }
        .listRowBackground(Theme.surfaceRaised)
    }

    private var organizeSection: some View {
        Section("Organize") {
            Picker(selection: $task.priority) {
                ForEach(PriorityLevel.allCases) { p in Text(p.title).tag(p.rawValue) }
            } label: { Label("Priority", systemImage: "flag") }
            if task.parent == nil {
                Picker(selection: Binding(get: { task.project }, set: { task.project = $0; env.tasks.didChange(task) })) {
                    Text("None").tag(Project?.none)
                    ForEach(projects) { p in Label(p.name, systemImage: p.icon).tag(Optional(p)) }
                } label: { Label("Project", systemImage: "folder") }
            }
            Button { showTagPicker = true } label: {
                HStack {
                    Label("Tags", systemImage: "number").foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(task.tags.isEmpty ? "None" : task.tags.map { "#" + $0.name }.joined(separator: " "))
                        .foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
            }
        }
        .listRowBackground(Theme.surfaceRaised)
    }

    private var notesSection: some View {
        Section("Notes") {
            TextField("Notes", text: $task.notes, axis: .vertical)
                .lineLimit(4...20)
                .focused($focus, equals: .notes)
        }
        .listRowBackground(Theme.surfaceRaised)
    }

    private var infoSection: some View {
        Section {
            LabeledContent("Created", value: task.createdAt.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Modified", value: task.updatedAt.formatted(date: .abbreviated, time: .shortened))
            if let c = task.completedAt { LabeledContent("Completed", value: c.formatted(date: .abbreviated, time: .shortened)) }
        }
        .font(.footnote)
        .foregroundStyle(Theme.textSecondary)
        .listRowBackground(Theme.surfaceRaised)
    }

    @ViewBuilder private var actionsSection: some View {
        if task.trashedAt != nil {
            Section {
                Button("Restore") { env.tasks.restore(task) }
                Button("Delete Permanently", role: .destructive) { confirmDelete = true }
            }
            .listRowBackground(Theme.surfaceRaised)
        }
    }
}

struct ChecklistRow: View {
    @Bindable var item: ChecklistItem
    var tint: Color
    var onChange: () -> Void

    var body: some View {
        HStack {
            Button { item.isDone.toggle(); onChange() } label: {
                Image(systemName: item.isDone ? "checkmark.square.fill" : "square")
                    .foregroundStyle(item.isDone ? tint : Theme.textTertiary)
                    .frame(width: 32, height: Metrics.minTouch)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isDone ? "Checked" : "Unchecked")
            TextField("Item", text: $item.text)
                .strikethrough(item.isDone)
                .foregroundStyle(item.isDone ? Theme.textSecondary : Theme.textPrimary)
                .onSubmit(onChange)
        }
    }
}

/// A date that can be switched off.
struct OptionalDateRow: View {
    var title: String
    @Binding var date: Date?
    @Binding var includesTime: Bool
    var icon: String
    var allowsTime = true

    var body: some View {
        Toggle(isOn: Binding(get: { date != nil }, set: { on in
            if on { date = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now) }
            else { date = nil; if allowsTime { includesTime = false } }
        })) {
            Label(title, systemImage: icon)
        }
        if date != nil {
            DatePicker(title + " date", selection: Binding(get: { date ?? .now }, set: { date = $0 }),
                       displayedComponents: includesTime ? [.date, .hourAndMinute] : [.date])
            if allowsTime {
                Toggle("Include time", isOn: $includesTime).padding(.leading, Spacing.xl)
            }
        }
    }
}

struct MinutesRow: View {
    var title: String
    @Binding var minutes: Int?
    var icon: String

    var body: some View {
        Stepper(value: Binding(get: { minutes ?? 0 }, set: { minutes = $0 == 0 ? nil : $0 }), in: 0...6000, step: 15) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text(minutes.map(Self.format) ?? "None").foregroundStyle(Theme.textSecondary).monospacedDigit()
            }
        }
    }

    static func format(_ m: Int) -> String {
        m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }
}

struct ReminderAddMenu: View {
    @Environment(AppEnvironment.self) private var env
    let task: TaskItem
    @State private var showCustom = false
    @State private var customDate = Date().addingTimeInterval(3600)

    var body: some View {
        Menu {
            Section("Relative to due date") {
                ForEach([0, 15, 60, 1440], id: \.self) { m in
                    Button(ReminderItem(minutesBeforeDue: m).label) { add(ReminderItem(minutesBeforeDue: m)) }
                        .disabled(task.dueDate == nil)
                }
            }
            Button("Specific Date & Time…") { showCustom = true }
        } label: {
            Label("Add Reminder", systemImage: "plus")
        }
        .sheet(isPresented: $showCustom) {
            NavigationStack {
                DatePicker("Remind me", selection: $customDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Reminder")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showCustom = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Add") { add(ReminderItem(date: customDate)); showCustom = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func add(_ r: ReminderItem) {
        task.reminders.append(r)
        env.tasks.didChange(task)
        Task { await env.reminders.requestAuthorizationIfNeeded(); env.reminders.scheduleRefresh() }
    }
}

struct TagPickerView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @Bindable var task: TaskItem
    @Query(sort: \Tag.name) private var tags: [Tag]
    @State private var newTag = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("New tag", text: $newTag).onSubmit(addTag)
                        Button("Add", action: addTag).disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section {
                    ForEach(tags) { tag in
                        let on = task.tags.contains { $0.id == tag.id }
                        Button {
                            if on { task.tags.removeAll { $0.id == tag.id } } else { task.tags.append(tag) }
                            env.tasks.didChange(task)
                        } label: {
                            HStack {
                                Circle().fill(Color(hexString: tag.colorHex) ?? .gray).frame(width: 10, height: 10)
                                Text(tag.name).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                if on { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                            .frame(minHeight: Metrics.minTouch)
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func addTag() {
        let name = newTag.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !name.isEmpty else { return }
        let tag = TagService(context: env.context).findOrCreate(name: name)
        if !task.tags.contains(where: { $0.id == tag.id }) { task.tags.append(tag) }
        newTag = ""
        env.tasks.didChange(task)
    }
}
