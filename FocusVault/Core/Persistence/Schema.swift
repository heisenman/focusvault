import Foundation
import SwiftData

/// Schema v1. When a model changes, add `SchemaV2` (copying the changed model types into a
/// `SchemaV2` namespace), add a `MigrationStage` to `FocusVaultMigrationPlan`, and bump
/// `BackupData.schemaVersion` if the backup JSON changes. See README "Migration strategy".
enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [TaskItem.self, ChecklistItem.self, ReminderItem.self, Tag.self,
         Space.self, Folder.self, Page.self, DocumentBlock.self, PageLink.self, TaskPageLink.self,
         Project.self, Milestone.self, Attachment.self, AttachmentRef.self, ActivityEvent.self]
    }
}

enum FocusVaultMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum PersistenceError: LocalizedError {
    case cannotOpenStore(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .cannotOpenStore(let e):
            "FocusVault couldn't open its database. Your data has not been deleted. (\(e.localizedDescription))"
        }
    }
}

enum PersistenceController {
    /// Opens (or creates) the on-disk store under Application Support/FocusVault/Store.
    static func makeContainer(paths: AppPaths) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = ModelConfiguration("FocusVault", schema: schema, url: paths.storeURL,
                                        allowsSave: true, cloudKitDatabase: .none)
        do {
            return try ModelContainer(for: schema, migrationPlan: FocusVaultMigrationPlan.self, configurations: config)
        } catch {
            throw PersistenceError.cannotOpenStore(underlying: error)
        }
    }

    /// In-memory container for previews and tests.
    static func makeInMemoryContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: config)
    }
}
