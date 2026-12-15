# FocusVault

A native, offline-only iPhone app that combines an Eisenhower Matrix task manager with a
hierarchical knowledge base. No accounts, servers, sync, analytics or third-party dependencies.

> **Status:** work in progress. See [PROGRESS.md](PROGRESS.md) for what is built, what is not,
> and build/test status. Don't treat a feature as done unless PROGRESS.md says it is.

## Feedback

Found a bug or have a request? Add a note to the [`feedback/`](feedback/) folder. Instructions are in its README.

## Build and run

Requirements: a Mac with **Xcode 16 or later**, iOS 18+ simulator or iPhone, and
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
git clone <this repo> && cd <repo>
xcodegen generate          # creates FocusVault.xcodeproj from project.yml
open FocusVault.xcodeproj
```

The `.xcodeproj` is generated from `project.yml` and isn't checked in; rerun `xcodegen generate`
after pulling changes that add or remove files.

**Running on an iPhone:**

1. In Xcode, select the **FocusVault** target, then **Signing & Capabilities**.
2. Pick your **Team**. A free Apple ID "Personal Team" works; installs from a free team expire after 7 days.
3. Change the **Bundle Identifier** from `com.example.focusvault` to something unique, like `com.yourname.focusvault`.
4. Connect the iPhone, select it as the run destination, and press ⌘R.
5. The first time, on the iPhone: **Settings › Privacy & Security › Developer Mode** must be on,
   and under **Settings › General › VPN & Device Management** you trust your developer certificate.

**Tests:**

- App unit and integration tests: ⌘U in Xcode, or the commands in `.github/workflows/ci.yml`.
- Core domain logic (also runs on Linux): `swift test --package-path Packages/FocusVaultCore`.
  On Linux without `libsqlite3-dev`, use `scripts/test-core-linux.sh`.
- CI: GitHub Actions builds the app and runs all tests on a macOS runner on every push.

## Architecture

Summary below; [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) has the data schema, design tokens and screen map.

```
FocusVault/                 iOS app target (SwiftUI + SwiftData)
  App/                      entry point, AppEnvironment (dependency container), Router, RootView
  Core/Models/              SwiftData @Model entities
  Core/Persistence/         schema + migration plan, AppPaths, FileStore (actor), SettingsStore
  Core/Services/            TaskService, ReminderService, SearchService, ErrorCenter
  Core/DesignSystem/        color/spacing/type tokens, shared components
  Features/<Feature>/       screens: Matrix, Tasks, Calendar, Projects, Search, Settings, Knowledge
  SharedComponents/         TaskRow, context menus
  Resources/                assets, Info.plist (generated), PrivacyInfo.xcprivacy
Packages/FocusVaultCore/    pure Swift package, no Apple-only APIs: classification rules, ordering,
                            recurrence, smart lists, reminder planning, quick-capture parsing,
                            block document model, wiki links, file-path safety, SHA-256,
                            SQLite FTS5 search index, .focusvaultbackup container
FocusVaultTests/            integration tests against real on-disk SwiftData
FocusVaultUITests/          UI flows (launched with -uiTesting into a temporary store)
```

Domain rules live in `FocusVaultCore` so they're unit-tested on any platform. Views call
services injected through `AppEnvironment` and never touch files or SQLite directly. File I/O
and indexing run off the main thread (`FileStore` and `SearchIndex` are actors).

## Key decisions

- **Minimum iOS: 18.0.** SwiftData on iOS 17 has known relationship and predicate defects, and the
  iOS 18 `Tab` API is used.
- **Quadrants:** the `isUrgent` and `isImportant` flags are the source of truth and the quadrant
  is derived from them. Moving a task between quadrants sets the flags. Tasks that haven't been
  classified (`isClassified == false`) live in the **Inbox** and never appear in the matrix, so
  the matrix always has exactly four quadrants.
- **Due dates never change urgency** unless the user turns on *Settings › Urgency Automation*.
  That rule only raises urgency ("due within N days"), never clears it, and marks tasks it changed.
- **Subtasks** are `TaskItem`s with a `parent`, so they have completion, notes, due dates and
  ordering, and they can nest.
- **Recurrence:** completing an occurrence creates the next one. Each occurrence has a
  key, `seriesID|yyyy-MM-dd` in the rule's time zone, that blocks duplicates. Times keep the
  same wall-clock time across daylight-saving changes. Missed occurrences skip to the next
  future date by default; *catch up* is optional.
- **Reminders** are local notifications. iOS allows 64 pending per app, so the soonest 60 are
  scheduled and the rest are topped up on launch, on foreground and after edits. Delivery is
  best-effort: iOS can delay or suppress notifications.

## Local storage

Everything lives in the app sandbox under `Application Support/FocusVault/`:

| Path | Contents | In iCloud/Finder device backup? |
|---|---|---|
| `Store/FocusVault.store` | SwiftData database | **Yes** |
| `Store/SearchIndex.sqlite` | FTS5 search index (rebuildable) | No |
| `Attachments/<xx>/<uuid>.<ext>` | imported files | **Yes** |
| `Images/<xx>/<uuid>.<ext>` | imported images | **Yes** |
| `Thumbnails/`, `Exports/`, `Temporary/` | caches and staging | No |

**Why user data is included in device backups:** "local-only" means FocusVault never sends data
anywhere. It doesn't mean the data should be lost when the user moves to a new iPhone.
iOS device backups are controlled by the user, and they can exclude FocusVault in iOS Settings.
Derived and cache data is excluded to keep backups small. For an app-independent copy there is a
portable **`.focusvaultbackup`** export ([format](docs/BACKUP_FORMAT.md)). *(The export UI is in
the remaining phases; see PROGRESS.md.)*

**Files picker and cloud providers:** the iOS Files picker can show iCloud Drive, Dropbox and
other providers. FocusVault always **copies** a picked file into its own storage before using it,
so a file is only treated as available offline after that copy succeeds.

**Data Protection:** files use `completeUntilFirstUserAuthentication` (encrypted by iOS until
the first unlock after a restart). App Lock (planned) adds Face ID in front of the UI. It does not
add encryption beyond what iOS already provides.

## Permissions

| Permission | Why | When asked |
|---|---|---|
| Notifications | task reminders | the first time a reminder is added |
| Camera | capture photos/documents for attachments | first camera use (Phase 5) |
| Face ID | optional App Lock | when App Lock is turned on (Phase 7) |

Photos import uses the system photo picker, which needs no library permission. The app makes
no network requests.

## Supported document formats (Phase 5, planned)

Any file can be imported and stored. Previews use Quick Look (PDF, images, Office documents,
CSV, TXT, and more) and PDFKit for PDFs (page navigation, zoom, text search). Text search inside
PDFs works only when the PDF contains real text; scanned PDFs need OCR, which is not implemented.
ZIP files are stored and can be exported, but they aren't extracted.

## Migration strategy

- `Core/Persistence/Schema.swift` defines `SchemaV1` and `FocusVaultMigrationPlan`. A model change
  adds `SchemaV2`, a frozen copy of the changed models, plus a `MigrationStage`: lightweight
  where possible, custom when data has to be transformed.
- The FTS search index has its own `user_version`. When it changes, the index is dropped and
  rebuilt from the database.
- Backup archives carry `formatVersion` and `dataSchemaVersion`. Newer backups are rejected with
  a clear message, and older ones are upgraded on import.
- Settings are versioned JSON under `FocusVault.Settings.v1`. New fields get defaults.

## Known limitations

See PROGRESS.md › Known defects / limitations.
