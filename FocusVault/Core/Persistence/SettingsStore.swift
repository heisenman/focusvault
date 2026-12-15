import Foundation
import SwiftUI
import Observation
import FocusVaultCore

enum AppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum LockTimeout: Int, Codable, CaseIterable, Identifiable {
    case immediately = 0, oneMinute = 60, fiveMinutes = 300, fifteenMinutes = 900, oneHour = 3600
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .immediately: "Immediately"
        case .oneMinute: "After 1 minute"
        case .fiveMinutes: "After 5 minutes"
        case .fifteenMinutes: "After 15 minutes"
        case .oneHour: "After 1 hour"
        }
    }
}

/// User settings. Small and Codable, so it is stored as one JSON value in UserDefaults
/// and included verbatim in `.focusvaultbackup` archives.
struct AppSettings: Codable, Equatable {
    var appearance: AppearanceMode = .system
    /// Hex overrides per quadrant raw value; missing = default color.
    var quadrantColorOverrides: [Int: String] = [:]
    /// Quadrant used by quick add when none is chosen (nil = Inbox).
    var defaultQuadrant: Int? = nil
    var urgencyRule = UrgencyAutomationRule()
    var taskSort: TaskSort = .manual
    var showCompletedInMatrix = false
    var defaultReminderMinutesBeforeDue: Int? = nil
    var notificationPrivacy: NotificationPrivacy = .titleOnly
    var editorSerifFont = false
    var editorSpellCheck = true
    var defaultSpaceID: UUID? = nil
    var appLockEnabled = false
    var lockTimeout: LockTimeout = .immediately
    var hideContentInAppSwitcher = true
    var weekStartsOnMonday = false

    static let defaultsKey = "FocusVault.Settings.v1"
}

@MainActor
@Observable
final class SettingsStore {
    private let defaults: UserDefaults
    var settings: AppSettings {
        didSet { if settings != oldValue { save() } }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: AppSettings.defaultsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettings()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: AppSettings.defaultsKey) }
    }

    func quadrantColor(_ q: Quadrant) -> Color {
        if let hex = settings.quadrantColorOverrides[q.rawValue], let c = Color(hexString: hex) { return c }
        return Theme.defaultQuadrantColor(q)
    }

    func resetQuadrantColors() { settings.quadrantColorOverrides = [:] }
}
