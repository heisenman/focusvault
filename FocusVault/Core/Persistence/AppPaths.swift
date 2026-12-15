import Foundation
import FocusVaultCore

/// All on-disk locations. Everything lives under Application Support/FocusVault inside the
/// app sandbox. Nothing is written to iCloud Drive or shared containers.
struct AppPaths: Sendable {
    let root: URL

    /// Production location.
    static func production() throws -> AppPaths {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return AppPaths(root: base.appendingPathComponent("FocusVault", isDirectory: true))
    }

    /// Isolated location for tests and UI tests (`-uiTesting` launch argument).
    static func temporary() -> AppPaths {
        AppPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent("FocusVault-\(UUID().uuidString)", isDirectory: true))
    }

    func directory(_ area: StorageArea) -> URL { root.appendingPathComponent(area.rawValue, isDirectory: true) }

    var storeURL: URL { directory(.store).appendingPathComponent("FocusVault.store") }
    var searchIndexURL: URL { directory(.store).appendingPathComponent("SearchIndex.sqlite") }

    /// Creates directories and applies the backup-exclusion policy:
    /// user data (Store, Attachments, Images) IS included in iCloud/Finder device backups so it
    /// survives phone migration; caches (Thumbnails, Exports, Temporary) are excluded.
    func prepare() throws {
        let fm = FileManager.default
        for area in StorageArea.allCases {
            var url = directory(area)
            try fm.createDirectory(at: url, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = area.excludedFromDeviceBackup
            try url.setResourceValues(values)
        }
        // The search index is derived data and can be rebuilt; exclude it from device backup.
        if fm.fileExists(atPath: searchIndexURL.path) {
            var idx = searchIndexURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? idx.setResourceValues(values)
        }
    }

    func url(forRelativePath path: String) throws -> URL {
        try FileSafety.resolve(relativePath: path, under: root)
    }
}
