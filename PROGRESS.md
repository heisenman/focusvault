# FocusVault progress

Last updated: 2026-12-14

## Build / test status

| What | Status |
|---|---|
| `FocusVaultCore` package | ✅ **65/65 tests pass** on Linux (Swift 6.4) and macOS (GitHub Actions) |
| iOS app target | ✅ **builds** on GitHub Actions (macos-latest, iOS Simulator), after the first round of compile fixes |
| App integration tests (`FocusVaultTests`) | ✅ **11/11 pass** on the iOS Simulator (real on-disk SwiftData) |
| UI tests (`FocusVaultUITests`) | ✅ **2/2 pass** on the iOS Simulator (create in quadrant → move via context menu → complete; Inbox capture). The matrix flow is slow (~6 min); its element lookups need tightening. |
| On a physical iPhone | ❓ not yet run |

## Phases

### Phase 1: project, architecture, schema, persistence, design system, navigation (code written)
- [x] Architecture, schema, design tokens, screen map (`docs/ARCHITECTURE.md`)
- [x] XcodeGen `project.yml`, Info.plist keys, privacy manifest, app icon, accent colors
- [x] SwiftData models for every entity + versioned schema + migration plan
- [x] `AppPaths` storage layout and backup-exclusion policy; `FileStore` actor (import, delete, recovery, usage, cleanup)
- [x] Settings store (Codable JSON)
- [x] Design system: color/spacing/type/motion tokens, cards, chips, progress ring, messages
- [x] Tab navigation, global quick add, Settings sheet, startup error screen, error alerts

### Phase 2: matrix, quick capture, editing, classification, drag-and-drop (code written)
- [x] 2×2 matrix: counts, compact previews that fit the screen, "+N more", per-quadrant add, Inbox banner, project filter
- [x] Drag and drop between quadrants (haptic on drop); context menu "Move To" as the accessible alternative
- [x] Quadrant list: manual reorder (persisted fractional keys), swipe actions, sort options, completed section, bulk select (complete/move/archive/trash), inline add
- [x] Quick capture with tokens (`tomorrow 9am !1 #work`), quadrant picker, due shortcuts, project
- [x] Full task editor: title, description, quadrant/flags, dates/times, estimate/actual, reminders, subtasks, checklist, priority, project, tags, notes, timestamps
- [x] Create, edit, duplicate (deep), complete/reopen, archive, trash/restore, permanent delete

### Phase 3: subtasks, recurrence, reminders, calendar, tags, projects (mostly written)
- [x] Nested subtasks with progress; checklists
- [x] Recurrence engine (daily/weekly/monthly/yearly, weekdays, intervals, end conditions, DST, missed policy, dedup), editor with preview
- [x] Reminders: relative/absolute, permission handling, 64-limit planner, privacy levels, "Complete" notification action, tap-to-open
- [x] Calendar: day/week/month
- [x] Tags (create, assign, filter lists, delete); Projects (list, detail overview/tasks/matrix, milestones, activity, archive/trash)
- [ ] Tag rename / color editing UI

### Phase 4: knowledge base and block editor — **not started (app UI)**
- [x] Core: block model (all block kinds, rich text runs, ID-based page links, tables, code with languages), markdown export, collapsed sections, list numbering, `[[` autocomplete detection and ranking, link diffing
- [ ] Spaces/folders/pages UI, breadcrumbs, favorites/pinned, move/duplicate/archive/trash
- [ ] Block editor (UITextView bridge per text block, formatting toolbar, block actions, undo, autosave)

### Phase 5: files — **not started (app UI)**
- [x] Core: path safety, SHA-256, import validation, shared-reference orphan logic; `FileStore` import/recovery
- [ ] Attachment service + UI, Quick Look, PDFKit viewer, Photos/camera, thumbnails, PDF text extraction

### Phase 6: links, backlinks, project dashboards, search — **partly written**
- [x] FTS5 search index (core, tested) + `SearchService` incremental indexing for tasks/projects + Search tab (scopes, highlighting, recent queries, archived toggle)
- [ ] Task↔page link UI, embedded task blocks, backlinks, page/attachment search results navigation

### Phase 7: backup/restore, app lock — **core only**
- [x] Core: `.focusvaultbackup` container with manifest, checksums, integrity checks (tested)
- [ ] Export/import UI, data.json DTOs, replacement restore, encrypted backups (optional), App Lock, app-switcher privacy shield

### Phase 8: polish, accessibility, performance — ongoing
- [ ] Dashboard (Today / Overdue / distribution / projects / recent pages)
- [ ] VoiceOver audit on device, Dynamic Type XXL layouts, small-screen (iPhone SE) pass

### Phase 9: tests and defect resolution — ongoing
- [x] Core unit tests (65)
- [x] Integration tests written: quadrant rules, inbox, manual order + restart persistence, recurrence dedup, subtasks cascade, trash/archive, duplicate, urgency rule, quick capture tags, search consistency, import orphan recovery
- [ ] UI tests for pages, PDFs, linking, backup/restore

## Known defects / limitations
- Never run on a real iPhone yet; drag-and-drop, haptics, notifications and layout on small screens need hands-on checking.
- The Knowledge tab shows a "not in this build yet" message, and Note/Page quick add is hidden until Phase 4.
- Search results for pages and files only switch to the Knowledge tab (no page navigation yet).
- Recurring tasks: future occurrences appear in the calendar only after the previous one is completed.
- `TaskListView` loads all root tasks with `@Query` and filters in memory. That's fine for thousands of tasks; very large stores would want predicate-backed queries per list.

## Next executable step
1. Speed up the slow matrix UI test (element lookups).
2. First on-device run; collect notes in `feedback/`.
3. Start Phase 4 (knowledge base UI and block editor).
