import SwiftUI
import SwiftData
import FocusVaultCore

struct SearchView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var query = ""
    @State private var scope: Scope = .all
    @State private var includeArchived = false
    @State private var hits: [SearchHit] = []
    @State private var recent = RecentSearches.load()
    @State private var searching = false
    @State private var path = NavigationPath()

    enum Scope: String, CaseIterable, Identifiable {
        case all, tasks, pages, projects, files
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var kinds: Set<SearchKind> {
            switch self {
            case .all: Set(SearchKind.allCases)
            case .tasks: [.task]
            case .pages: [.page]
            case .projects: [.project]
            case .files: [.attachment]
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    recentSection
                } else if hits.isEmpty && !searching {
                    ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                } else {
                    ForEach(SearchKind.allCases) { kind in
                        let group = hits.filter { $0.kind == kind }
                        if !group.isEmpty {
                            Section {
                                ForEach(group) { hit in
                                    Button { open(hit) } label: { SearchHitRow(hit: hit) }
                                        .buttonStyle(.plain)
                                }
                            } header: { SectionTitle(title: kind.title, count: group.count) }
                            .listRowBackground(Theme.surfaceRaised)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .screenBackground()
            .navigationTitle("Search")
            .toolbar {
                GlobalToolbar()
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Tasks, pages, projects, files")
            .searchScopes($scope) {
                ForEach(Scope.allCases) { Text($0.title).tag($0) }
            }
            .onSubmit(of: .search) { RecentSearches.add(query); recent = RecentSearches.load() }
            .task(id: "\(query)|\(scope.rawValue)|\(includeArchived)") {
                // Debounce typing; cancelled automatically when the id changes.
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                searching = true
                hits = await env.search.search(query, kinds: scope.kinds, includeArchived: includeArchived)
                searching = false
            }
            .navigationDestination(for: Project.self) { ProjectDetailView(project: $0) }
            .navigationDestination(for: TaskItem.self) { TaskDetailView(task: $0) }
            .navigationDestination(for: Quadrant.self) { q in QuadrantListView(quadrant: q) }
            .navigationDestination(for: SmartList.self) { l in TaskListView(filter: .smart(l)) }
        }
    }

    private var recentSection: some View {
        Group {
            Section {
                Toggle("Include archived & trashed", isOn: $includeArchived)
            }
            .listRowBackground(Theme.surfaceRaised)
            if !recent.isEmpty {
                Section {
                    ForEach(recent, id: \.self) { q in
                        Button { query = q } label: {
                            Label(q, systemImage: "clock.arrow.circlepath").foregroundStyle(Theme.textPrimary)
                        }
                        .frame(minHeight: Metrics.minTouch)
                    }
                } header: {
                    HStack {
                        SectionTitle(title: "Recent")
                        Button("Clear") { RecentSearches.clear(); recent = [] }.font(.caption)
                    }
                }
                .listRowBackground(Theme.surfaceRaised)
            }
            Section {
                Text("Search runs entirely on this iPhone. Text inside PDFs is searchable when the PDF contains real text; scanned PDFs (images of text) are not.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Color.clear)
        }
    }

    private func open(_ hit: SearchHit) {
        RecentSearches.add(query)
        recent = RecentSearches.load()
        switch hit.kind {
        case .task:
            if let t = env.tasks.task(id: hit.id) { path.append(t) }
        case .project:
            let id = hit.id
            var d = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id }); d.fetchLimit = 1
            if let p = try? env.context.fetch(d).first { path.append(p) }
        case .page, .attachment:
            KnowledgeFeature.open(hit: hit, env: env)
        }
    }
}

struct SearchHitRow: View {
    let hit: SearchHit
    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.title.isEmpty ? "Untitled" : hit.title).foregroundStyle(Theme.textPrimary).lineLimit(2)
                if !hit.snippet.isEmpty {
                    highlighted(hit.snippet).font(.footnote).foregroundStyle(Theme.textSecondary).lineLimit(3)
                }
                if hit.isArchived { Chip(text: "Archived or trashed", tint: Theme.textSecondary) }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Metrics.minTouch)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch hit.kind {
        case .task: "checkmark.circle"
        case .page: "doc.text"
        case .project: "folder"
        case .attachment: "paperclip"
        }
    }

    private func highlighted(_ s: String) -> Text {
        SearchHit.segments(s).reduce(Text("")) { acc, seg in
            acc + (seg.highlighted ? Text(seg.text).bold().foregroundColor(Theme.textPrimary) : Text(seg.text))
        }
    }
}
