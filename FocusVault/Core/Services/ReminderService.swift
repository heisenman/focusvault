import Foundation
import SwiftData
import UserNotifications
import FocusVaultCore

/// Schedules on-device reminders with UserNotifications.
///
/// - iOS keeps at most 64 pending notifications per app. We schedule the soonest 60 and
///   top up on every refresh (launch, foreground, any task edit). Reminders beyond that window
///   are not lost; they are scheduled once earlier ones have fired and the app next refreshes.
/// - Recurring tasks: each occurrence is its own task with its own reminders, so only the
///   current open occurrence has notifications pending.
/// - Delivery is best-effort: iOS may delay or drop local notifications (Focus modes, Low Power,
///   notification settings, device off). The app never promises exact delivery.
@MainActor
@Observable
final class ReminderService {
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var lastDeferredCount = 0
    private let center: UNUserNotificationCenter?
    private let settings: SettingsStore
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    static let categoryID = "TASK_REMINDER"
    static let completeActionID = "COMPLETE_TASK"

    /// `center == nil` disables scheduling (unit tests).
    init(settings: SettingsStore, center: UNUserNotificationCenter? = .current()) {
        self.settings = settings
        self.center = center
    }

    func attach(context: ModelContext) {
        self.context = context
        let complete = UNNotificationAction(identifier: Self.completeActionID, title: "Complete", options: [])
        // Hidden previews respect the user's notification privacy choice even on the lock screen.
        let category = UNNotificationCategory(identifier: Self.categoryID, actions: [complete], intentIdentifiers: [],
                                              hiddenPreviewsBodyPlaceholder: "Task reminder", options: [])
        center?.setNotificationCategories([category])
    }

    func refreshAuthorization() async {
        guard let center else { return }
        authorization = await center.notificationSettings().authorizationStatus
    }

    /// Asks for permission the first time a reminder is added. Returns whether reminders can be delivered.
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        guard let center else { return false }
        await refreshAuthorization()
        if authorization == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorization()
        }
        return authorization == .authorized || authorization == .provisional || authorization == .ephemeral
    }

    var isDenied: Bool { authorization == .denied }

    /// Coalesces many edits into one reschedule.
    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.refreshNow()
        }
    }

    func refreshNow() async {
        guard let center, let context else { return }
        await refreshAuthorization()
        let desired = desiredReminders(context: context)
        let pending = Set(await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("reminder-") })
        guard authorization != .denied else {
            center.removePendingNotificationRequests(withIdentifiers: Array(pending))
            return
        }
        let plan = ReminderPlanner.plan(desired: desired.map(\.planned), pendingIdentifiers: pending, now: .now)
        lastDeferredCount = plan.deferred.count
        center.removePendingNotificationRequests(withIdentifiers: plan.toRemove)
        let byID = Dictionary(desired.map { ($0.planned.identifier, $0) }, uniquingKeysWith: { a, _ in a })
        for p in plan.toAdd {
            guard let info = byID[p.identifier] else { continue }
            let request = makeRequest(info)
            try? await center.add(request)
        }
    }

    /// Reschedules everything (used after notification-privacy changes, since content changed).
    func rescheduleAll() async {
        guard let center else { return }
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("reminder-") }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        await refreshNow()
    }

    func cancel(_ reminders: [ReminderItem]) {
        guard let center else { return }
        let ids = reminders.map(\.notificationID)
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    private struct Desired {
        var planned: PlannedReminder
        var title: String
        var details: String
    }

    private func desiredReminders(context: ModelContext) -> [Desired] {
        let d = FetchDescriptor<ReminderItem>()
        let all = (try? context.fetch(d)) ?? []
        return all.compactMap { r in
            guard let task = r.task, !task.isCompleted, task.trashedAt == nil, task.archivedAt == nil,
                  let fire = r.trigger?.fireDate(due: task.effectiveDueForReminders) else { return nil }
            return Desired(planned: PlannedReminder(identifier: r.notificationID, taskID: task.id, fireDate: fire),
                           title: task.title, details: task.details)
        }
    }

    private func makeRequest(_ d: Desired) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        let shown = settings.settings.notificationPrivacy.content(title: d.title, details: d.details.isEmpty ? nil : d.details)
        content.title = shown.title
        content.body = shown.body
        content.sound = .default
        content.categoryIdentifier = Self.categoryID
        content.threadIdentifier = "tasks"
        content.userInfo = ["taskID": d.planned.taskID.uuidString]
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d.planned.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        return UNNotificationRequest(identifier: d.planned.identifier, content: content, trigger: trigger)
    }
}

extension TaskItem {
    /// Due moment used for relative reminders: the due time, or 09:00 on the due day for date-only tasks.
    var effectiveDueForReminders: Date? {
        guard let due = dueDate else { return nil }
        if hasDueTime { return due }
        return Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: due)
    }
}
