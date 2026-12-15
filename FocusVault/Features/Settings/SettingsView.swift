import SwiftUI
import SwiftData
import FocusVaultCore

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(SettingsStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $store.settings.appearance) {
                        ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    NavigationLink("Quadrant Colors") { QuadrantColorsView() }
                }

                Section {
                    Picker("Quick add goes to", selection: $store.settings.defaultQuadrant) {
                        Text("Inbox").tag(Int?.none)
                        ForEach(Quadrant.allCases) { q in Text(q.title).tag(Optional(q.rawValue)) }
                    }
                    Toggle("Show completed in matrix", isOn: $store.settings.showCompletedInMatrix)
                    Picker("Sort tasks by", selection: $store.settings.taskSort) {
                        ForEach(TaskSort.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Week starts on Monday", isOn: $store.settings.weekStartsOnMonday)
                } header: { Text("Tasks") }

                Section {
                    Toggle("Due dates raise urgency", isOn: $store.settings.urgencyRule.isEnabled)
                    if store.settings.urgencyRule.isEnabled {
                        Stepper("Within \(store.settings.urgencyRule.withinDays) day\(store.settings.urgencyRule.withinDays == 1 ? "" : "s")",
                                value: $store.settings.urgencyRule.withinDays, in: 0...14)
                    }
                } header: {
                    Text("Urgency Automation")
                } footer: {
                    Text(store.settings.urgencyRule.explanation)
                }
                .onChange(of: store.settings.urgencyRule) { env.tasks.applyUrgencyRuleToAll() }

                Section {
                    Picker("Default reminder", selection: $store.settings.defaultReminderMinutesBeforeDue) {
                        Text("None").tag(Int?.none)
                        Text("At due time").tag(Optional(0))
                        Text("15 min before").tag(Optional(15))
                        Text("1 hour before").tag(Optional(60))
                        Text("1 day before").tag(Optional(1440))
                    }
                    Picker("Notification content", selection: $store.settings.notificationPrivacy) {
                        ForEach(NotificationPrivacy.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: store.settings.notificationPrivacy) { Task { await env.reminders.rescheduleAll() } }
                    NotificationStatusRow()
                } header: {
                    Text("Reminders")
                } footer: {
                    Text("“Hide Content” shows only “You have a task reminder.” Date-only tasks use 9:00 AM for reminders relative to the due date.")
                }

                Section("Storage") {
                    NavigationLink("Storage & Cleanup") { StorageView() }
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.versionString)
                    NavigationLink("Privacy") { PrivacyInfoView() }
                }
            }
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct NotificationStatusRow: View {
    @Environment(AppEnvironment.self) private var env
    var body: some View {
        HStack {
            Text("Notifications")
            Spacer()
            switch env.reminders.authorization {
            case .authorized, .provisional, .ephemeral:
                Text("Allowed").foregroundStyle(Theme.success)
            case .denied:
                Button("Turned Off — Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.callout)
            default:
                Button("Allow") { Task { await env.reminders.requestAuthorizationIfNeeded() } }
            }
        }
        .task { await env.reminders.refreshAuthorization() }
    }
}

struct QuadrantColorsView: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        Form {
            ForEach(Quadrant.allCases) { q in
                Section(q.title) {
                    ColorPicker("Color", selection: Binding(
                        get: { store.quadrantColor(q) },
                        set: { store.settings.quadrantColorOverrides[q.rawValue] = $0.hexString }), supportsOpacity: false)
                    HStack {
                        Circle().fill(store.quadrantColor(q)).frame(width: 12, height: 12)
                        Text(q.subtitle).font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityHidden(true)
                }
            }
            Section {
                Button("Reset to Defaults") { store.resetQuadrantColors() }
            } footer: {
                Text("Quadrants are always labeled by name, so color is never the only cue.")
            }
        }
        .navigationTitle("Quadrant Colors")
    }
}

struct StorageView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var usage: StorageUsage?
    @State private var available: Int64?
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                if let usage {
                    ForEach(StorageArea.allCases, id: \.self) { area in
                        LabeledContent(label(area), value: ByteCountFormatter.string(fromByteCount: usage.bytesByArea[area] ?? 0, countStyle: .file))
                    }
                    LabeledContent("Total", value: ByteCountFormatter.string(fromByteCount: usage.total, countStyle: .file)).bold()
                } else {
                    ProgressView()
                }
                if let available {
                    LabeledContent("Free on iPhone", value: ByteCountFormatter.string(fromByteCount: available, countStyle: .file))
                }
            } header: { Text("FocusVault Storage") }

            Section {
                Button("Clear Caches & Temporary Files") {
                    Task {
                        let freed = await env.fileStore.clearCaches()
                        message = "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))."
                        await load()
                    }
                }
                Button("Rebuild Search Index") {
                    Task { await env.search.rebuild(context: env.context); message = "Search index rebuilt." }
                }
                .disabled(env.search.isRebuilding)
            } footer: {
                Text(message ?? "Caches (thumbnails, temporary imports, staged exports) are rebuilt automatically when needed.")
            }

            Section("Where your data lives") {
                Text("Everything is stored on this iPhone in FocusVault's private storage. It is included in your iPhone's iCloud or computer backup (unless you turned that off for this app), so it moves with you to a new phone. Caches and the search index are excluded from device backups.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
        .navigationTitle("Storage")
        .task { await load() }
    }

    private func load() async {
        usage = await env.fileStore.usage()
        available = await env.fileStore.availableCapacity()
    }

    private func label(_ a: StorageArea) -> String {
        switch a {
        case .store: "Database"
        case .attachments: "Files"
        case .images: "Images"
        case .thumbnails: "Thumbnails (cache)"
        case .exports: "Exports (temporary)"
        case .temporary: "Temporary"
        }
    }
}

struct PrivacyInfoView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.l) {
                Group {
                    Text("FocusVault works entirely on your iPhone.").font(.headline)
                    Text("• No account, no server, no sync, no analytics, no ads, no tracking.")
                    Text("• Nothing you create is sent anywhere by FocusVault. The app makes no network requests.")
                    Text("• Your data is stored in the app's private storage and protected by iOS Data Protection when your iPhone is locked.")
                    Text("• iOS includes app data in your iPhone's iCloud or computer backup. You can turn that off for FocusVault in iOS Settings › [your name] › iCloud › Manage Account Storage › Backups.")
                    Text("• When you import a file through the Files picker, FocusVault copies it into its own storage, so it stays available offline even if the original was in a cloud provider.")
                }
                .font(.callout)
            }
            .padding(Spacing.l)
        }
        .screenBackground()
        .navigationTitle("Privacy")
    }
}

extension Bundle {
    var versionString: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}
