import SwiftUI
import FocusVaultCore

/// Feature flag for the knowledge base (Phase 4). While false, Note/Page quick-add options are hidden
/// and the Knowledge tab says plainly that the feature is not built yet, rather than offering
/// controls that do nothing.
enum KnowledgeFeature {
    static let isAvailable = false

    @MainActor
    static func open(hit: SearchHit, env: AppEnvironment) {
        env.router.selectedTab = .knowledge
    }
}

struct KnowledgeHomeView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("Knowledge Base", systemImage: "books.vertical")
            } description: {
                Text("Spaces, folders and pages with the block editor are not in this build yet (planned for Phase 4).")
            }
            .screenBackground()
            .navigationTitle("Knowledge")
            .toolbar { GlobalToolbar() }
        }
    }
}

struct QuickAddPageForm: View {
    @Environment(\.dismiss) private var dismiss
    let kind: QuickAddKind
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Not Available Yet", systemImage: "doc.text",
                                   description: Text("Pages and notes arrive with the knowledge base."))
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
