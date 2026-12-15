import SwiftUI
import SwiftData
import FocusVaultCore

/// Day / week / month views over the same task records (by due date).
/// Only tasks that exist are shown: a repeating task's future occurrences appear once created
/// (each occurrence is created when the previous one is completed).
struct CalendarView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(SettingsStore.self) private var settings
    @Query(filter: #Predicate<TaskItem> { $0.parent == nil && $0.trashedAt == nil && $0.archivedAt == nil && $0.dueDate != nil },
           sort: \TaskItem.dueDate) private var tasks: [TaskItem]

    @State private var mode: Mode = .week
    @State private var selectedDay = Calendar.current.startOfDay(for: .now)

    enum Mode: String, CaseIterable, Identifiable {
        case day, week, month
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    private var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = settings.settings.weekStartsOnMonday ? 2 : 1
        return c
    }

    var body: some View {
        let byDay = Dictionary(grouping: tasks) { calendar.startOfDay(for: $0.dueDate!) }
        List {
            Section {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                header
                switch mode {
                case .day: EmptyView()
                case .week: weekStrip(byDay)
                case .month: monthGrid(byDay)
                }
            }
            .listRowBackground(Theme.surfaceRaised)

            Section {
                let dayTasks = (byDay[selectedDay] ?? []).sorted { ($0.isCompleted ? 1 : 0, $0.dueDate!) < ($1.isCompleted ? 1 : 0, $1.dueDate!) }
                if dayTasks.isEmpty {
                    Text("Nothing due").foregroundStyle(Theme.textSecondary).frame(minHeight: Metrics.minTouch)
                } else {
                    ForEach(dayTasks) { t in
                        NavigationLink(value: t) { TaskRow(task: t, showQuadrant: true) }
                            .contextMenu { TaskContextMenu(task: t) }
                    }
                }
            } header: {
                SectionTitle(title: selectedDay.formatted(date: .complete, time: .omitted))
            }
            .listRowBackground(Theme.surfaceRaised)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Calendar")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Today") { withAnimation { selectedDay = calendar.startOfDay(for: .now) } }
            }
        }
    }

    private var header: some View {
        HStack {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: Metrics.minTouch, height: Metrics.minTouch) }
                .accessibilityLabel("Previous \(mode.rawValue)")
            Spacer()
            Text(headerTitle).font(.headline)
            Spacer()
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: Metrics.minTouch, height: Metrics.minTouch) }
                .accessibilityLabel("Next \(mode.rawValue)")
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
    }

    private var headerTitle: String {
        switch mode {
        case .day: selectedDay.formatted(.dateTime.weekday(.wide).month().day())
        case .week:
            let days = weekDays
            return "\(days.first!.formatted(.dateTime.month(.abbreviated).day())) – \(days.last!.formatted(.dateTime.month(.abbreviated).day()))"
        case .month: selectedDay.formatted(.dateTime.month(.wide).year())
        }
    }

    private func step(_ dir: Int) {
        let comp: Calendar.Component = mode == .day ? .day : mode == .week ? .weekOfYear : .month
        if let d = calendar.date(byAdding: comp, value: dir, to: selectedDay) {
            withAnimation(.snappy) { selectedDay = calendar.startOfDay(for: d) }
        }
    }

    private var weekDays: [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: selectedDay)?.start ?? selectedDay
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private func weekStrip(_ byDay: [Date: [TaskItem]]) -> some View {
        HStack(spacing: Spacing.xs) {
            ForEach(weekDays, id: \.self) { d in dayCell(d, count: byDay[d]?.filter { !$0.isCompleted }.count ?? 0, showWeekday: true) }
        }
    }

    private func monthGrid(_ byDay: [Date: [TaskItem]]) -> some View {
        let interval = calendar.dateInterval(of: .month, for: selectedDay)!
        let firstWeekday = calendar.component(.weekday, from: interval.start)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7
        let dayCount = calendar.range(of: .day, in: .month, for: selectedDay)?.count ?? 30
        let days: [Date?] = Array(repeating: nil, count: leading) +
            (0..<dayCount).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
        let symbols = Array(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1)...] + calendar.veryShortStandaloneWeekdaySymbols[..<(calendar.firstWeekday - 1)])
        return VStack(spacing: Spacing.xs) {
            HStack {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.caption2).foregroundStyle(Theme.textSecondary).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.xs), count: 7), spacing: Spacing.xs) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                    if let d { dayCell(d, count: byDay[d]?.filter { !$0.isCompleted }.count ?? 0, showWeekday: false) }
                    else { Color.clear.frame(height: Metrics.minTouch) }
                }
            }
        }
    }

    private func dayCell(_ d: Date, count: Int, showWeekday: Bool) -> some View {
        let selected = calendar.isDate(d, inSameDayAs: selectedDay)
        let today = calendar.isDateInToday(d)
        return Button { withAnimation(.snappy) { selectedDay = d } } label: {
            VStack(spacing: 2) {
                if showWeekday { Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundStyle(Theme.textSecondary) }
                Text("\(calendar.component(.day, from: d))")
                    .font(.callout.weight(today ? .bold : .regular))
                    .foregroundStyle(selected ? Color.white : today ? Theme.accent : Theme.textPrimary)
                Circle().fill(count > 0 ? (selected ? Color.white : Theme.accent) : .clear).frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: Metrics.minTouch)
            .background(selected ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: Radius.chip))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(d.formatted(date: .complete, time: .omitted)), \(count) tasks due")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
