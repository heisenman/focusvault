import SwiftUI
import FocusVaultCore

/// Round completion toggle with a 44 pt hit area.
struct CompletionButton: View {
    var isCompleted: Bool
    var tint: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isCompleted ? tint : Theme.textTertiary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: Metrics.minTouch, height: Metrics.minTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: isCompleted) { old, new in !old && new }
        .accessibilityLabel(isCompleted ? "Completed" : "Not completed")
        .accessibilityHint(isCompleted ? "Double-tap to reopen" : "Double-tap to complete")
    }
}

struct PriorityIndicator: View {
    var priority: Int
    var body: some View {
        if priority > 0 {
            Image(systemName: "flag.fill")
                .font(.caption2)
                .foregroundStyle(priority >= 3 ? Theme.danger : priority == 2 ? Theme.warning : Theme.accent)
                .accessibilityLabel(PriorityLevel(rawValue: priority)?.title ?? "")
        }
    }
}

enum PriorityLevel: Int, CaseIterable, Identifiable {
    case none = 0, low, medium, high
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .none: "No Priority"
        case .low: "Low Priority"
        case .medium: "Medium Priority"
        case .high: "High Priority"
        }
    }
}

struct Chip: View {
    var text: String
    var systemImage: String? = nil
    var tint: Color = Theme.textSecondary

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text).lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(tint)
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, Spacing.xxs + 1)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

/// Due-date label colored by state (overdue / today / later).
struct DueLabel: View {
    var date: Date
    var hasTime: Bool
    var isCompleted: Bool

    var body: some View {
        let cal = Calendar.current
        let effective = effectiveDueDate(date, hasTime: hasTime, calendar: cal) ?? date
        let overdue = !isCompleted && effective < .now
        let today = cal.isDateInToday(date)
        Label {
            Text(Self.format(date, hasTime: hasTime))
        } icon: {
            Image(systemName: overdue ? "exclamationmark.circle" : "calendar")
        }
        .labelStyle(.titleAndIcon)
        .font(.caption)
        .foregroundStyle(overdue ? Theme.danger : today ? Theme.accent : Theme.textSecondary)
        .accessibilityLabel((overdue ? "Overdue, due " : "Due ") + Self.format(date, hasTime: hasTime))
    }

    static func format(_ date: Date, hasTime: Bool) -> String {
        let cal = Calendar.current
        let time = hasTime ? " " + date.formatted(date: .omitted, time: .shortened) : ""
        if cal.isDateInToday(date) { return "Today" + time }
        if cal.isDateInTomorrow(date) { return "Tomorrow" + time }
        if cal.isDateInYesterday(date) { return "Yesterday" + time }
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: .now)
        let day = date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
        return day + time
    }
}

struct ProgressRing: View {
    var fraction: Double
    var tint: Color = Theme.accent
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

/// Section header used throughout lists.
struct SectionTitle: View {
    var title: String
    var count: Int? = nil
    var body: some View {
        HStack {
            Text(title.uppercased()).font(Typo.sectionHeader).foregroundStyle(Theme.textSecondary)
            if let count { Text("\(count)").font(Typo.sectionHeader).foregroundStyle(Theme.textTertiary) }
            Spacer()
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// Error banner with an optional action.
struct InlineMessage: View {
    enum Style { case info, warning, error }
    var style: Style
    var text: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            Image(systemName: style == .info ? "info.circle" : style == .warning ? "exclamationmark.triangle" : "xmark.octagon")
                .foregroundStyle(tint)
            Text(text).font(.callout).foregroundStyle(Theme.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
            if let actionTitle, let action {
                Button(actionTitle, action: action).font(.callout.weight(.semibold))
            }
        }
        .padding(Spacing.m)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private var tint: Color {
        switch style {
        case .info: Theme.accent
        case .warning: Theme.warning
        case .error: Theme.danger
        }
    }
}
