import Foundation
import UniformTypeIdentifiers
import FocusVaultCore

/// Result of copying one file into app storage (before the database row is finalized).
struct ImportedFile: Sendable {
    let id: UUID
    let displayName: String
    let contentType: UTType
    let byteSize: Int64
    let sha256: String
    let relativePath: String
}

enum FileStoreError: LocalizedError {
    case unreadable(String)
    case insufficientSpace(needed: Int64, available: Int64)
    case copyFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let n): "“\(n)” couldn't be read. If it's stored in a cloud provider, make sure it has finished downloading."
        case .insufficientSpace(let needed, let available):
            "Not enough storage on this iPhone. The file needs \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)); \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) is free."
        case .copyFailed(let m): "The file couldn't be saved: \(m)"
        }
    }
}

struct StorageUsage: Sendable {
    var bytesByArea: [StorageArea: Int64] = [:]
    var total: Int64 { bytesByArea.values.reduce(0, +) }
}

struct RecoveryReport: Sendable {
    var removedTemporaryFiles = 0
    /// Files on disk that no Attachment row references (left by interrupted imports).
    var orphanFiles: [String] = []
}

/// All binary file I/O. An actor, so copies, hashing and deletion never run on the main thread.
actor FileStore {
    let paths: AppPaths
    private let fm = FileManager.default

    init(paths: AppPaths) { self.paths = paths }

    // MARK: Import

    /// Copies an external file (Files picker, share sheet, Photos) into app storage:
    /// 1. copy into Temporary/ (security-scoped access is the caller's job for picker URLs)
    /// 2. validate size/type, check free space, hash
    /// 3. atomically move into Attachments/ or Images/
    /// The caller then inserts the `Attachment` row. If the app dies between 3 and the row
    /// insert, `recover(knownPaths:)` reports the file as an orphan on next launch.
    func importFile(from source: URL, suggestedName: String? = nil) throws -> ImportedFile {
        let name = FileSafety.sanitizedDisplayName(suggestedName ?? source.lastPathComponent)
        let values = try? source.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        let size = Int64(values?.fileSize ?? 0)
        try FileSafety.validateImport(name: name, byteSize: size)
        try ensureSpace(for: size)

        let id = UUID()
        let temp = paths.directory(.temporary).appendingPathComponent(id.uuidString)
        do {
            try fm.copyItem(at: source, to: temp)
        } catch {
            throw FileStoreError.unreadable(name)
        }
        return try finalizeImport(tempURL: temp, id: id, name: name,
                                  declaredType: values?.contentType ?? UTType(filenameExtension: (name as NSString).pathExtension))
    }

    /// Imports in-memory data (camera captures, Photos picker transferables).
    func importData(_ data: Data, name: String, type: UTType?) throws -> ImportedFile {
        let clean = FileSafety.sanitizedDisplayName(name)
        try FileSafety.validateImport(name: clean, byteSize: Int64(data.count))
        try ensureSpace(for: Int64(data.count))
        let id = UUID()
        let temp = paths.directory(.temporary).appendingPathComponent(id.uuidString)
        do { try data.write(to: temp, options: .atomic) }
        catch { throw FileStoreError.copyFailed(error.localizedDescription) }
        return try finalizeImport(tempURL: temp, id: id, name: clean, declaredType: type)
    }

    private func finalizeImport(tempURL: URL, id: UUID, name: String, declaredType: UTType?) throws -> ImportedFile {
        do {
            let size = Int64((try fm.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?.int64Value ?? 0)
            try FileSafety.validateImport(name: name, byteSize: size)
            let sha = try Checksum.sha256Hex(fileAt: tempURL)
            let type = declaredType ?? .data
            let area: StorageArea = type.conforms(to: .image) ? .images : .attachments
            let relative = FileSafety.storagePath(for: id, originalName: name, area: area)
            let dest = try paths.url(forRelativePath: relative)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: tempURL, to: dest)   // same volume: atomic rename
            try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dest.path)
            return ImportedFile(id: id, displayName: name, contentType: type, byteSize: size, sha256: sha, relativePath: relative)
        } catch {
            try? fm.removeItem(at: tempURL)
            throw error
        }
    }

    // MARK: Access & deletion

    func url(for relativePath: String) throws -> URL { try paths.url(forRelativePath: relativePath) }

    func exists(_ relativePath: String) -> Bool {
        guard let url = try? paths.url(forRelativePath: relativePath) else { return false }
        return fm.fileExists(atPath: url.path)
    }

    /// Deletes a stored binary and its cached thumbnails. Callers must have checked that no
    /// `AttachmentRef` still points at it (see `AttachmentService.purgeUnreferenced`).
    func deleteFile(relativePath: String, attachmentID: UUID) throws {
        let url = try paths.url(forRelativePath: relativePath)
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        let thumbs = paths.directory(.thumbnails)
        if let items = try? fm.contentsOfDirectory(atPath: thumbs.path) {
            for item in items where item.hasPrefix(attachmentID.uuidString) {
                try? fm.removeItem(at: thumbs.appendingPathComponent(item))
            }
        }
    }

    // MARK: Maintenance

    /// Launch-time recovery: clears Temporary/ and lists stored files unknown to the database.
    func recover(knownPaths: Set<String>) -> RecoveryReport {
        var report = RecoveryReport()
        let temp = paths.directory(.temporary)
        if let items = try? fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil) {
            for item in items { if (try? fm.removeItem(at: item)) != nil { report.removedTemporaryFiles += 1 } }
        }
        for area in [StorageArea.attachments, .images] {
            let dir = paths.directory(area).resolvingSymlinksInPath()
            guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { continue }
            for case let url as URL in e where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                // Compare resolved paths: on iOS /var is a symlink to /private/var.
                let full = url.resolvingSymlinksInPath().path
                guard full.hasPrefix(dir.path + "/") else { continue }
                let relative = area.rawValue + "/" + String(full.dropFirst(dir.path.count + 1))
                if !knownPaths.contains(relative) { report.orphanFiles.append(relative) }
            }
        }
        return report
    }

    func removeOrphans(_ relativePaths: [String]) -> Int {
        var removed = 0
        for p in relativePaths {
            if let url = try? paths.url(forRelativePath: p), (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    func clearCaches() -> Int64 {
        var freed: Int64 = 0
        for area in [StorageArea.thumbnails, .temporary, .exports] {
            freed += size(of: paths.directory(area))
            if let items = try? fm.contentsOfDirectory(at: paths.directory(area), includingPropertiesForKeys: nil) {
                for i in items { try? fm.removeItem(at: i) }
            }
        }
        return freed
    }

    func usage() -> StorageUsage {
        var u = StorageUsage()
        for area in StorageArea.allCases { u.bytesByArea[area] = size(of: paths.directory(area)) }
        return u
    }

    func availableCapacity() -> Int64? {
        let values = try? paths.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    func ensureSpace(for bytes: Int64) throws {
        // Keep 50 MB headroom so the database can still save.
        let needed = bytes + 50 * 1024 * 1024
        if let available = availableCapacity(), available < needed {
            throw FileStoreError.insufficientSpace(needed: bytes, available: available)
        }
    }

    private func size(of dir: URL) -> Int64 {
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}
