import SwiftUI
import FocusVaultCore

/// Edits a task's recurrence rule. Saved when the user taps Save; "Don't Repeat" clears it.
struct RecurrenceEditor: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem

    @State private var preset: Preset = .none
    @State private var frequency: RecurrenceFrequency = .daily
    @State private var interval = 1
    @State private var weekdays: Set<Weekday> = []
    @State private var endKind: EndKind = .never
    @State private var endCount = 10
    @State private var endDate = Calendar.current.date(byAdding: .month, value: 3, to: .now) ?? .now
    @State private var missedPolicy: MissedOccurrencePolicy = .skipToNext
    @State private var loaded = false

    enum Preset: String, CaseIterable, Identifiable {
        case none, daily, weekdays, weekly, monthly, yearly, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: "Don't Repeat"
            case .daily: "Every Day"
            case .weekdays: "Every Weekday"
            case .weekly: "Every Week"
            case .monthly: "Every Month"
            case .yearly: "Every Year"
            case .custom: "Custom"
            }
        }
    }

    enum EndKind: String, CaseIterable, Identifiable {
        case never, count, date
        var id: String { rawValue }
        var title: String { self == .never ? "Never" : self == .count ? "After" : "On Date" }
    }

    var body: some View {
        Form {
            Section {
                Picker("Repeat", selection: $preset) {
                    ForEach(Preset.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if preset == .custom {
                Section("Custom") {
                    Picker("Frequency", selection: $frequency) {
                        Text("Daily").tag(RecurrenceFrequency.daily)
                        Text("Weekly").tag(RecurrenceFrequency.weekly)
                        Text("Monthly").tag(RecurrenceFrequency.monthly)
                        Text("Yearly").tag(RecurrenceFrequency.yearly)
                    }
                    Stepper("Every \(interval) \(unitName)", value: $interval, in: 1...365)
                    if frequency == .weekly {
                        WeekdayPicker(selection: $weekdays)
                    }
                }
            }
            if preset != .none {
                Section("Ends") {
                    Picker("Ends", selection: $endKind) {
                        ForEach(EndKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if endKind == .count { Stepper("After \(endCount) times", value: $endCount, in: 1...999) }
                    if endKind == .date { DatePicker("End date", selection: $endDate, displayedComponents: .date) }
                }
                Section {
                    Picker("If missed", selection: $missedPolicy) {
                        Text("Skip to next date").tag(MissedOccurrencePolicy.skipToNext)
                        Text("Catch up one at a time").tag(MissedOccurrencePolicy.catchUp)
                    }
                } footer: {
                    Text("When you complete a repeating task, the next one is created with the same details. Times stay the same local time across daylight-saving changes.")
                }
                if let rule = buildRule() {
                    Section("Preview") {
                        let anchor = task.dueDate ?? task.startDate ?? .now
                        let upcoming = RecurrenceEngine.occurrences(anchor: anchor, rule: rule,
                                                                    in: anchor..<(Calendar.current.date(byAdding: .year, value: 3, to: anchor) ?? anchor), limit: 5)
                        ForEach(upcoming, id: \.self) { d in
                            Text(d.formatted(date: .complete, time: task.hasDueTime ? .shortened : .omitted)).font(.callout)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .screenBackground()
        .navigationTitle("Repeat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    task.recurrence = buildRule()
                    if task.recurrence == nil { task.seriesID = nil; task.seriesAnchor = nil; task.occurrenceKey = nil }
                    env.tasks.didChange(task)
                    dismiss()
                }
            }
        }
        .onAppear(perform: load)
    }

    private var unitName: String {
        let base = ["daily": "day", "weekly": "week", "monthly": "month", "yearly": "year"][frequency.rawValue] ?? ""
        return interval == 1 ? base : base + "s"
    }

    private func buildRule() -> RecurrenceRule? {
        let end: RecurrenceEnd = endKind == .never ? .never : endKind == .count ? .afterOccurrences(endCount) : .onDate(endDate)
        var rule: RecurrenceRule
        switch preset {
        case .none: return nil
        case .daily: rule = RecurrenceRule(frequency: .daily)
        case .weekdays: rule = RecurrenceRule(frequency: .weekly, weekdays: Weekday.workdays)
        case .weekly: rule = RecurrenceRule(frequency: .weekly)
        case .monthly: rule = RecurrenceRule(frequency: .monthly)
        case .yearly: rule = RecurrenceRule(frequency: .yearly)
        case .custom: rule = RecurrenceRule(frequency: frequency, interval: interval, weekdays: frequency == .weekly ? weekdays : [])
        }
        rule.end = end
        rule.missedPolicy = missedPolicy
        // Keep the original time zone for an existing series so its wall-clock time doesn't shift.
        if let existing = task.recurrence { rule.timeZoneIdentifier = existing.timeZoneIdentifier }
        return rule
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let r = task.recurrence else { return }
        frequency = r.frequency; interval = r.interval; weekdays = r.weekdays; missedPolicy = r.missedPolicy
        switch r.end {
        case .never: endKind = .never
        case .afterOccurrences(let n): endKind = .count; endCount = n
        case .onDate(let d): endKind = .date; endDate = d
        }
        if r.interval == 1 {
            switch r.frequency {
            case .daily: preset = .daily
            case .weekly where r.weekdays == Weekday.workdays: preset = .weekdays
            case .weekly where r.weekdays.isEmpty: preset = .weekly
            case .monthly: preset = .monthly
            case .yearly: preset = .yearly
            default: preset = .custom
            }
        } else {
            preset = .custom
        }
    }
}

struct WeekdayPicker: View {
    @Binding var selection: Set<Weekday>
    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(Weekday.allCases, id: \.self) { d in
                let on = selection.contains(d)
                Button {
                    if on { selection.remove(d) } else { selection.insert(d) }
                } label: {
                    Text(String(d.shortName.prefix(2)))
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: Metrics.minTouch)
                        .foregroundStyle(on ? Color.white : Theme.textPrimary)
                        .background(on ? Theme.accent : Theme.surfaceSunken, in: RoundedRectangle(cornerRadius: Radius.chip))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(d.shortName)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
