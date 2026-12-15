import SwiftUI
import SwiftData
import FocusVaultCore

struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(Router.self) private var router
    @State private var errors = ErrorCenter.shared

    var body: some View {
        @Bindable var router = router
        TabView(selection: $router.selectedTab) {
            Tab("Matrix", systemImage: "square.grid.2x2", value: AppTab.matrix) {
                MatrixScreen()
            }
            Tab("Tasks", systemImage: "checklist", value: AppTab.tasks) {
                TasksHomeView()
            }
            Tab("Knowledge", systemImage: "books.vertical", value: AppTab.knowledge) {
                KnowledgeHomeView()
            }
            Tab("Projects", systemImage: "folder", value: AppTab.projects) {
                ProjectsView()
            }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                SearchView()
            }
        }
        .tint(Theme.accent)
        .sheet(item: $router.presentedTask) { task in
            NavigationStack {
                TaskDetailView(task: task)
                    .navigationDestination(for: TaskItem.self) { TaskDetailView(task: $0) }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Close") { router.presentedTask = nil } }
                    }
            }
        }
        .sheet(item: $router.quickAdd) { kind in
            QuickAddSheet(kind: kind)
        }
        .sheet(isPresented: $router.showSettings) {
            SettingsView()
        }
        .alert(errors.current?.title ?? "", isPresented: Binding(get: { errors.current != nil }, set: { if !$0 { errors.current = nil } })) {
            Button("OK", role: .cancel) { errors.current = nil }
        } message: {
            Text(errors.current?.message ?? "")
        }
    }
}

/// Toolbar items shared by every tab's root screen: universal quick add and Settings.
struct GlobalToolbar: ToolbarContent {
    @Environment(Router.self) private var router

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { router.showSettings = true } label: {
                Image(systemName: "gearshape").frame(minWidth: Metrics.minTouch, minHeight: Metrics.minTouch)
            }
            .accessibilityLabel("Settings")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                ForEach(QuickAddKind.available) { kind in
                    Button { router.quickAdd = kind } label: { Label("New \(kind.title)", systemImage: kind.systemImage) }
                }
            } label: {
                Image(systemName: "plus.circle.fill").font(.title3).frame(minWidth: Metrics.minTouch, minHeight: Metrics.minTouch)
            } primaryAction: {
                router.quickAdd = .task
            }
            .accessibilityLabel("Quick Add")
            .accessibilityHint("Tap to add a task. Touch and hold for more options.")
            .accessibilityIdentifier("quickAddButton")
        }
    }
}

extension QuickAddKind {
    /// Kinds whose destination screens exist in this build.
    static var available: [QuickAddKind] { KnowledgeFeature.isAvailable ? allCases : [.task, .project] }
}
