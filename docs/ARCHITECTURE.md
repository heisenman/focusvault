# FocusVault Architecture

FocusVault is a native, offline-only iPhone app (iOS 18+, Swift 6, SwiftUI, SwiftData).
It has no accounts, servers, sync, analytics or third-party dependencies.

## 1. Layers and modules

```
┌──────────────────────────────────────────────────────────────┐
│ FocusVault (app target, Apple-only)                          │
│  App/            entry point, dependency container, root nav │
│  Features/*      SwiftUI screens + small view models         │
│  SharedComponents reusable views (cards, chips, empty states)│
│  Core/DesignSystem tokens: color, type, spacing, motion      │
│  Core/Models     SwiftData @Model entities (persistence)     │
│  Core/Persistence ModelContainer, schema versions, FileStore │
│  Core/Services   TaskService, ReminderService, ImportService,│
│                  SearchService, BackupService, LockService…  │
├──────────────────────────────────────────────────────────────┤
│ FocusVaultCore (local Swift package, Foundation only)        │
│  Pure domain logic, compiled and unit-tested on Linux + Apple│
│  Classification, ordering, recurrence, smart lists, reminder │
│  planning, block document model, wiki links, file safety,    │
│  SHA-256, backup container format, SQLite FTS5 search index  │
└──────────────────────────────────────────────────────────────┘
```

Rules:
- **Views never touch FileManager or SQLite directly.** They call services injected
  through `AppEnvironment` (`@Environment(AppEnvironment.self)`).
- **Domain rules live in FocusVaultCore** as pure functions over value types, so they
  are testable without a simulator. SwiftData models delegate to them
  (e.g. `TaskItem.setQuadrant(_:)` calls `Classification.flags(for:)`).
- **File I/O and indexing run off the main actor** (`FileStore` and `SearchIndex` are
  actors / non-isolated types used from detached tasks).

## 2. Data schema (SwiftData)

All entities carry `id: UUID` (stable, never reused), `createdAt`, `updatedAt`.
Cross-entity references that must survive rename/move use IDs, not titles.

| Entity | Key fields | Relationships / deletion |
|---|---|---|
| `TaskItem` | title, details, status (open/completed), isClassified, isUrgent, isImportant, priority (0–3), start/due, hasDueTime, estimate/actual minutes, notes, sortKey (per quadrant), recurrence (JSON), seriesID + occurrenceKey, archivedAt, trashedAt, completedAt | project (nullify), tags (many-many), parent ⇄ subtasks (cascade), checklist (cascade), reminders (cascade), attachments (via `AttachmentRef`, cascade refs only), pageLinks (`TaskPageLink`, cascade) |
| `ChecklistItem` | text, isDone, sortKey | owner task (inverse) |
| `ReminderItem` | kind (absolute / relativeToDue), date or offset minutes, notificationID | task (inverse) |
| `Project` | name, details, colorToken, icon, status, sortKey, archivedAt, trashedAt | tasks (nullify), pages (nullify), milestones (cascade) |
| `Milestone` | title, dueDate, isDone, sortKey | project (inverse) |
| `Tag` | name (unique, case-insensitive), colorToken | tasks, pages (many-many, nullify) |
| `Space` | name, icon, sortKey | folders (cascade), root pages (cascade) |
| `Folder` | name, sortKey, parentFolder | space, subfolders (cascade), pages (cascade) |
| `Page` | title, icon, coverAttachmentID, isFavorite, isPinned, sortKey, archivedAt, trashedAt, contentVersion | space/folder/parentPage, children (cascade), blocks (cascade), outgoing `PageLink` (cascade), project (nullify), tags |
| `DocumentBlock` | id, kind, sortKey, payload (JSON, `BlockPayload` from Core), indent | page (inverse) |
| `PageLink` | sourcePageID, targetPageID, blockID | owned by source page; backlinks are a query on targetPageID |
| `TaskPageLink` | taskID, pageID, blockID? (where it was created), createdAt | owned by task; queried from page side by pageID |
| `Attachment` | id, originalFilename, uti, byteSize, sha256, relativePath, importedAt, state (importing/ready/missing), textExtractionState | `AttachmentRef` rows (many owners) |
| `AttachmentRef` | attachmentID, ownerKind (task/page/project/block), ownerID, caption | binary deleted only when last ref + trash purge |
| `AppSettings` | singleton row: appearance, quadrant colors, urgency rule, sort, notification privacy, lock, editor prefs | — |

**Inbox / four-quadrant model.** A task is either *classified* (`isClassified == true`,
quadrant derived from `isUrgent`/`isImportant`) or *unclassified* (lives in the Inbox,
flags ignored). The matrix only ever shows classified tasks, so the 2×2 model is never
violated by a fifth "unknown" quadrant. Classifying = choosing a quadrant or setting both flags.

**Urgency automation.** Off by default. When enabled, the rule is explicit:
"a classified task due within N days is shown as urgent". It sets `isUrgent = true`
once (recorded in `urgencyAutoSetAt`) and never clears a user-set flag.

**Recurrence.** A recurring series shares `seriesID`. Each concrete task has
`occurrenceKey = "<seriesID>|<yyyy-MM-dd in the rule's time zone>"`. Completing an
occurrence creates the next one only if no task with that key exists (dedup across
restarts and double taps). Dates are computed with `Calendar` in the rule's stored
time zone, keeping wall-clock time across DST changes. Missed occurrences: default
policy is *skip to next future date*; optional *catch up* creates the oldest missed one.

**Ordering.** Manual order uses `sortKey: Double` with midpoint insertion; when the gap
gets too small the list is renumbered (`Ordering.rebalance`).

## 3. Files on disk

```
Application Support/FocusVault/
  Store/FocusVault.store           SwiftData (SQLite)
  Store/SearchIndex.sqlite         FTS5 index (rebuildable, derived data)
  Attachments/<2-char shard>/<uuid>.<ext>
  Images/<2-char shard>/<uuid>.<ext>
  Thumbnails/<uuid>@<px>.jpg       cache, regenerable
  Exports/                         backups staged for share sheet
  Temporary/                       imports in progress; swept on launch
```

**Backups.** App data *is* included in the user's iCloud/Finder device backup (the
default for Application Support). This is deliberate: users expect their notes to
survive a phone migration. Derived data (Thumbnails, SearchIndex, Temporary, Exports)
is marked `isExcludedFromBackup`. Users who want a portable, app-independent copy use
**Export Backup** (`.focusvaultbackup`, see `docs/BACKUP_FORMAT.md`).

**Import safety.** Picker URL → security-scoped copy into `Temporary/` → validate size and
type → SHA-256 → atomic move into `Attachments/` → insert `Attachment` row with
`state = ready`. On launch, `FileStore.recover()` deletes orphan temp files, marks rows whose
file is missing as `missing`, and lists files with no row for cleanup.

## 4. Design tokens

| Token | Light | Dark |
|---|---|---|
| `surface.base` | #F7F5F0 warm off-white | #17181A deep charcoal |
| `surface.raised` | #FFFFFF | #212226 |
| `surface.sunken` | #EFECE5 | #111214 |
| `border.subtle` | #E3DFD6 | #2E3035 |
| `text.primary` | #1D1D1F | #F2F1EE |
| `text.secondary` | #6B6A66 | #A3A29E |
| `accent` | #3D5A80 ink blue | #8FB3E0 |
| `q1` Do First (coral) | #D9735F | #E58B78 |
| `q2` Schedule (blue) | #5B84B1 | #7FA3CC |
| `q3` Delegate (amber) | #D4A247 | #E2B866 |
| `q4` Eliminate (sage) | #7E9F7F | #9BB99B |

Spacing 4/8/12/16/24/32 · radii 8 (chip) / 12 (card) / 20 (quadrant panel) ·
type: SF Pro via Dynamic Type text styles, New York (`.serif`) optional for reading ·
elevation: 1 px subtle border + a single soft shadow (y 1, blur 3, 6% black) · motion:
`.snappy(duration: 0.25)`, replaced by opacity fades under Reduce Motion.

## 5. Screen map

```
TabView
├─ Matrix        MatrixView (2×2) → QuadrantListView → TaskDetailView
│                 toolbar: Dashboard, Settings, project filter
├─ Tasks         SmartListsView (Inbox, Today, Upcoming, Overdue, All, Completed,
│                 Calendar day/week/month, Tags) → TaskListView → TaskDetailView
├─ Knowledge     SpacesView → SpaceView (folders + pages tree) → PageEditorView
│                 Favorites / Pinned / Recent at top; Trash
├─ Projects      ProjectsView → ProjectDetailView (overview, matrix, tasks,
│                 milestones, pages, attachments, activity)
└─ Search        SearchView (scopes: All, Tasks, Pages, Projects, Files)
Global: QuickAddButton (Task / Note / Page / Project) · SettingsView (sheet) ·
LockScreenView overlay · PrivacyShield for app-switcher snapshots
```

## 6. Implementation dependencies

Core package (no deps) → Models → Persistence/FileStore → Services → DesignSystem →
Features. Search depends on Models + Core.SearchIndex; Backup depends on all
Models + FileStore + Core.BackupContainer.
