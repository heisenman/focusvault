import SwiftUI
import SwiftData
import FocusVaultCore

/// Universal quick add. Tasks use single-field capture with inline tokens; "Details" opens the full editor.
struct QuickAddSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let kind: QuickAddKind
    var presetQuadrant: Quadrant? = nil
    var presetProject: Project? = nil

    var body: some View {
        switch kind {
        case .task: QuickAddTaskForm(presetQuadrant: presetQuadrant, presetProject: presetProject)
        case .project: QuickAddProjectForm()
        case .note, .page: QuickAddPageForm(kind: kind)
        }
    }
}

struct QuickAddTaskForm: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    var presetQuadrant: Quadrant?
    var presetProject: Project?

    @State private var text = ""
    @State private var quadrant: Quadrant?
    @State private var due: DueChoice = .none
    @State private var customDue = Date()
    @State private var project: Project?
    @State private var initialized = false
    @FocusState private var focused: Bool
    @Query(filter: #Predicate<Project> { $0.trashedAt == nil && $0.archivedAt == nil }, sort: \Project.sortKey) private var projects: [Project]

    enum DueChoice: Hashable { case none, today, tomorrow, nextWeek, custom }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    TextField("What needs doing?", text: $text, axis: .vertical)
                        .font(.title3)
                        .lineLimit(1...4)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { save(openDetails: false) }
                        .padding(Spacing.m)
                        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                        .accessibilityIdentifier("quickAddTitle")

                    if let hint = parsedHint {
                        Text(hint).font(.caption).foregroundStyle(Theme.textSecondary)
                    }

                    VStack(alignment: .leading, spacing: Spacing.s) {
                        SectionTitle(title: "Quadrant")
                        QuadrantPicker(selection: $quadrant, allowsInbox: true)
                    }

                    VStack(alignment: .leading, spacing: Spacing.s) {
                        SectionTitle(title: "Due")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Spacing.s) {
                                dueChip("None", .none)
                                dueChip("Today", .today)
                                dueChip("Tomorrow", .tomorrow)
                                dueChip("Next Week", .nextWeek)
                                dueChip("Pick…", .custom)
                            }
                        }
                        if due == .custom {
                            DatePicker("Due date", selection: $customDue, displayedComponents: [.date])
                                .datePickerStyle(.graphical)
                        }
                    }

                    if !projects.isEmpty {
                        VStack(alignment: .leading, spacing: Spacing.s) {
                            SectionTitle(title: "Project")
                            Picker("Project", selection: $project) {
                                Text("None").tag(Project?.none)
                                ForEach(projects) { p in Text(p.name).tag(Optional(p)) }
                            }
                            .pickerStyle(.menu)
                        }
                    }

                    Text("Tip: type “tomorrow 9am !1 #work” to set date, quadrant and tags.")
                        .font(.footnote).foregroundStyle(Theme.textTertiary)
                }
                .padding(Spacing.l)
            }
            .screenBackground()
            .navigationTitle("New Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { save(openDetails: false) }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("quickAddSave")
                }
                ToolbarItem(placement: .bottomBar) {
                    Button { save(openDetails: true) } label: { Label("Add with Details", systemImage: "square.and.pencil") }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                guard !initialized else { return }
                initialized = true
                quadrant = presetQuadrant ?? settings.settings.defaultQuadrant.flatMap(Quadrant.init(rawValue:))
                project = presetProject
                focused = true
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var parsedHint: String? {
        let r = QuickCaptureParser.parse(text)
        var parts: [String] = []
        if let q = r.quadrant { parts.append(q.title) }
        if let d = r.dueDate { parts.append(DueLabel.format(d, hasTime: r.hasTime)) }
        if !r.tags.isEmpty { parts.append(r.tags.map { "#" + $0 }.joined(separator: " ")) }
        return parts.isEmpty ? nil : "Will set: " + parts.joined(separator: " · ")
    }

    private func dueChip(_ title: String, _ value: DueChoice) -> some View {
        Button { withAnimation(.snappy) { due = value } } label: {
            Text(title)
                .font(.subheadline)
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: 36)
                .foregroundStyle(due == value ? Color.white : Theme.textPrimary)
                .background(due == value ? Theme.accent : Theme.surfaceRaised, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.borderSubtle, lineWidth: due == value ? 0 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(due == value ? .isSelected : [])
    }

    private func save(openDetails: Bool) {
        guard let task = env.tasks.quickCapture(text, defaultQuadrant: quadrant, project: project) else { return }
        if task.dueDate == nil {
            let cal = Calendar.current
            let today = cal.startOfDay(for: .now)
            switch due {
            case .none: break
            case .today: task.dueDate = today
            case .tomorrow: task.dueDate = cal.date(byAdding: .day, value: 1, to: today)
            case .nextWeek: task.dueDate = cal.date(byAdding: .day, value: 7, to: today)
            case .custom: task.dueDate = cal.startOfDay(for: customDue)
            }
            if task.dueDate != nil, let m = settings.settings.defaultReminderMinutesBeforeDue, task.reminders.isEmpty {
                task.reminders.append(ReminderItem(minutesBeforeDue: m))
            }
            env.tasks.applyUrgencyRule(to: task)
            env.tasks.didChange(task)
        }
        dismiss()
        if openDetails {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                env.router.presentedTask = task
            }
        }
    }
}

/// 2×2 quadrant chooser plus optional Inbox. Used by quick add and the task editor.
struct QuadrantPicker: View {
    @Environment(SettingsStore.self) private var settings
    @Binding var selection: Quadrant?
    var allowsInbox: Bool

    var body: some View {
        VStack(spacing: Spacing.s) {
            Grid(horizontalSpacing: Spacing.s, verticalSpacing: Spacing.s) {
                GridRow { cell(.doFirst); cell(.schedule) }
                GridRow { cell(.delegate); cell(.eliminate) }
            }
            if allowsInbox {
                Button { selection = nil } label: {
                    HStack {
                        Image(systemName: "tray")
                        Text("Inbox (decide later)")
                        Spacer()
                        if selection == nil { Image(systemName: "checkmark") }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, Spacing.m)
                    .frame(minHeight: Metrics.minTouch)
                    .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .strokeBorder(selection == nil ? Theme.accent : Theme.borderSubtle, lineWidth: selection == nil ? 2 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == nil ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func cell(_ q: Quadrant) -> some View {
        let color = settings.quadrantColor(q)
        let selected = selection == q
        return Button { selection = q } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Image(systemName: q.systemImage)
                    Text(q.title).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    if selected { Image(systemName: "checkmark.circle.fill") }
                }
                .font(.subheadline)
                Text(q.subtitle).font(.caption2).foregroundStyle(Theme.textSecondary).lineLimit(2)
            }
            .foregroundStyle(selected ? color : Theme.textPrimary)
            .padding(Spacing.m)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(color.opacity(selected ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(selected ? color : Theme.borderSubtle, lineWidth: selected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(q.title), \(q.subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("pickQuadrant-\(q.rawValue)")
    }
}

struct QuickAddProjectForm: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var colorHex = Theme.swatches[1].hex
    @State private var icon = "folder"
    @FocusState private var focused: Bool

    static let icons = ["folder", "briefcase", "hammer", "wrench.and.screwdriver", "graduationcap", "house", "heart",
                        "airplane", "cart", "book", "chart.bar", "cpu", "paintbrush", "leaf", "star"]

    var body: some View {
        NavigationStack {
            Form {
                TextField("Project name", text: $name).focused($focused).font(.title3)
                Section("Color") { SwatchPicker(selection: $colorHex) }
                Section("Icon") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: Spacing.s) {
                        ForEach(Self.icons, id: \.self) { i in
                            Button { icon = i } label: {
                                Image(systemName: i).frame(width: 44, height: 44)
                                    .foregroundStyle(icon == i ? Color(hexString: colorHex) ?? Theme.accent : Theme.textSecondary)
                                    .background(icon == i ? (Color(hexString: colorHex) ?? Theme.accent).opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: Radius.chip))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(i)
                            .accessibilityAddTraits(icon == i ? .isSelected : [])
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle("New Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        ProjectService(env: env).create(name: name, icon: icon, colorHex: colorHex)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }
}

struct SwatchPicker: View {
    @Binding var selection: String
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: Spacing.s) {
            ForEach(Theme.swatches, id: \.hex) { s in
                Button { selection = s.hex } label: {
                    Circle().fill(Color(hexString: s.hex) ?? .gray)
                        .frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(Theme.textPrimary, lineWidth: selection == s.hex ? 2 : 0).padding(-4))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.name)
                .accessibilityAddTraits(selection == s.hex ? .isSelected : [])
            }
        }
    }
}
