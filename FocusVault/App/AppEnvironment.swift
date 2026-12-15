import Foundation
import SwiftData
import SwiftUI
import FocusVaultCore

enum AppTab: Hashable {
    case matrix, tasks, knowledge, projects, search
}

/// Navigation state shared across tabs (deep links from notifications, search, quick add).
@MainActor
@Observable
final class Router {
    var selectedTab: AppTab = .matrix
    /// Task opened in a sheet from anywhere (notification tap, search result, page link).
    var presentedTask: TaskItem?
    var quickAdd: QuickAddKind?
    var showSettings = false
}

enum QuickAddKind: String, Identifiable, CaseIterable {
    case task, note, page, project
    var id: String { rawValue }
    var title: String {
        switch self {
        case .task: "Task"
        case .note: "Note"
        case .page: "Page"
        case .project: "Project"
        }
    }
    var systemImage: String {
        switch self {
        case .task: "checkmark.circle"
        case .note: "note.text"
        case .page: "doc.text"
        case .project: "folder"
        }
    }
}

/// Dependency container. Created once at launch and injected with `.environment(_:)`.
/// Services take their dependencies explicitly so tests can build them with in-memory stores.
@MainActor
@Observable
final class AppEnvironment {
    let paths: AppPaths
    let container: ModelContainer
    let settings: SettingsStore
    let fileStore: FileStore
    let reminders: ReminderService
    let search: SearchService
    let tasks: TaskService
    let router = Router()
    let isUITesting: Bool

    var context: ModelContext { container.mainContext }

    init(paths: AppPaths, container: ModelContainer, settings: SettingsStore, searchIndex: SearchIndex?,
         notificationsEnabled: Bool, isUITesting: Bool = false) {
        self.paths = paths
        self.container = container
        self.settings = settings
        self.isUITesting = isUITesting
        fileStore = FileStore(paths: paths)
        reminders = ReminderService(settings: settings, center: notificationsEnabled ? .current() : nil)
        search = SearchService(index: searchIndex)
        tasks = TaskService(context: container.mainContext, settings: settings, reminders: reminders, search: search)
        reminders.attach(context: container.mainContext)
    }

    /// Production environment. `-uiTesting` launches use a fresh temporary store.
    static func live() throws -> AppEnvironment {
        let uiTesting = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        let paths = uiTesting ? AppPaths.temporary() : try AppPaths.production()
        try paths.prepare()
        let container = try PersistenceController.makeContainer(paths: paths)
        let defaults = uiTesting ? (UserDefaults(suiteName: "FocusVault.UITests") ?? .standard) : .standard
        if uiTesting { defaults.removePersistentDomain(forName: "FocusVault.UITests") }
        // A broken search index must never block launch: fall back to rebuilding it.
        let index: SearchIndex? = (try? SearchIndex(url: paths.searchIndexURL)) ?? {
            try? FileManager.default.removeItem(at: paths.searchIndexURL)
            return try? SearchIndex(url: paths.searchIndexURL)
        }()
        return AppEnvironment(paths: paths, container: container, settings: SettingsStore(defaults: defaults),
                              searchIndex: index, notificationsEnabled: !uiTesting, isUITesting: uiTesting)
    }

    /// In-memory environment with sample data, for SwiftUI previews.
    static func preview() -> AppEnvironment {
        let container = try! PersistenceController.makeInMemoryContainer()
        let env = AppEnvironment(paths: .temporary(), container: container,
                                 settings: SettingsStore(defaults: UserDefaults(suiteName: "preview") ?? .standard),
                                 searchIndex: try? SearchIndex(url: nil), notificationsEnabled: false)
        SampleData.insert(into: env)
        return env
    }

    /// Launch work: crash recovery, urgency rule, reminders, search consistency. Runs after first frame.
    func onLaunch() async {
        await recoverFiles()
        tasks.applyUrgencyRuleToAll()
        await reminders.refreshNow()
        if UserDefaults.standard.integer(forKey: "FocusVault.SearchIndexBuiltVersion") < SearchIndex.schemaVersion || isUITesting {
            await search.rebuild(context: context)
            UserDefaults.standard.set(SearchIndex.schemaVersion, forKey: "FocusVault.SearchIndexBuiltVersion")
        }
    }

    func onForeground() async {
        tasks.applyUrgencyRuleToAll()
        await reminders.refreshNow()
    }

    /// Detects interrupted imports: rows stuck in `importing` are removed; rows whose file is
    /// missing are flagged; files with no row are deleted (they were never visible to the user).
    private func recoverFiles() async {
        let all = (try? context.fetch(FetchDescriptor<Attachment>())) ?? []
        var known = Set<String>()
        for a in all {
            if a.state == .importing {
                context.delete(a)
                continue
            }
            known.insert(a.relativePath)
            let exists = await fileStore.exists(a.relativePath)
            if !exists, a.state != .missing { a.state = .missing }
            if exists, a.state == .missing { a.state = .ready }
        }
        try? context.save()
        let report = await fileStore.recover(knownPaths: known)
        if !report.orphanFiles.isEmpty { _ = await fileStore.removeOrphans(report.orphanFiles) }
    }
}
