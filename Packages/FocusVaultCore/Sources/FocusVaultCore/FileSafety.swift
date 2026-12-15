import Foundation

public enum FileSafetyError: Error, Equatable, LocalizedError {
    case pathEscapesRoot(String)
    case emptyName
    case tooLarge(byteSize: Int64, limit: Int64)
    case blockedType(String)

    public var errorDescription: String? {
        switch self {
        case .pathEscapesRoot: "The file path is not allowed."
        case .emptyName: "The file has no name."
        case .tooLarge(let size, let limit):
            "This file is \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)). The limit is \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file))."
        case .blockedType(let ext): "Files of type .\(ext) can't be imported."
        }
    }
}

/// Categories of app-managed storage under Application Support/FocusVault.
public enum StorageArea: String, CaseIterable, Sendable {
    case attachments = "Attachments"
    case images = "Images"
    case thumbnails = "Thumbnails"
    case exports = "Exports"
    case temporary = "Temporary"
    case store = "Store"

    /// Derived/cache data that is excluded from iOS device backups.
    public var excludedFromDeviceBackup: Bool {
        switch self {
        case .thumbnails, .exports, .temporary: true
        case .attachments, .images, .store: false
        }
    }
}

public enum FileSafety {
    /// Default per-file import limit (2 GiB). Large enough for big PDFs/videos, small enough
    /// to keep backups manageable. Adjustable by callers.
    public static let defaultImportLimit: Int64 = 2 * 1024 * 1024 * 1024

    /// Executable and script types we never store (they can't run on iOS, but we don't want
    /// to re-export them as "safe" attachments either).
    public static let blockedExtensions: Set<String> = ["app", "ipa", "exe", "dll", "dylib", "so", "command"]

    /// Display-safe version of a user-provided filename: strips directories, control
    /// characters and leading dots, and limits length. Never used as a storage path.
    public static func sanitizedDisplayName(_ name: String) -> String {
        let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        var cleaned = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { cleaned = "Untitled" }
        if cleaned.count > 200 {
            let ext = (cleaned as NSString).pathExtension
            let base = String(cleaned.prefix(200 - ext.count - 1))
            cleaned = ext.isEmpty ? base : base + "." + ext
        }
        return cleaned
    }

    /// A lowercase alphanumeric extension (max 10 chars), or "" if none/invalid.
    public static func safeExtension(for name: String) -> String {
        let ext = (sanitizedDisplayName(name) as NSString).pathExtension.lowercased()
        guard ext.count <= 10, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return "" }
        return ext
    }

    /// Collision-resistant relative storage path, never derived from user input except the
    /// validated extension: "<Area>/<first 2 hex of id>/<uuid>.<ext>".
    public static func storagePath(for id: UUID, originalName: String, area: StorageArea) -> String {
        let uuid = id.uuidString.lowercased()
        let ext = safeExtension(for: originalName)
        let file = ext.isEmpty ? uuid : "\(uuid).\(ext)"
        return "\(area.rawValue)/\(uuid.prefix(2))/\(file)"
    }

    /// Resolves a stored relative path against `root`, rejecting absolute paths and any
    /// path that would escape the root (e.g. via "..", from a corrupt row or a hostile backup).
    public static func resolve(relativePath: String, under root: URL) throws -> URL {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/"), !relativePath.contains("\0") else {
            throw FileSafetyError.pathEscapesRoot(relativePath)
        }
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.isEmpty, !components.contains(where: { $0 == ".." || $0 == "." }) else {
            throw FileSafetyError.pathEscapesRoot(relativePath)
        }
        let resolved = components.reduce(root) { $0.appendingPathComponent(String($1)) }.standardizedFileURL
        let rootPath = root.standardizedFileURL.path
        guard resolved.path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else {
            throw FileSafetyError.pathEscapesRoot(relativePath)
        }
        return resolved
    }

    public static func validateImport(name: String, byteSize: Int64, limit: Int64 = defaultImportLimit) throws {
        let ext = safeExtension(for: name)
        if blockedExtensions.contains(ext) { throw FileSafetyError.blockedType(ext) }
        if byteSize > limit { throw FileSafetyError.tooLarge(byteSize: byteSize, limit: limit) }
    }
}

/// Reference counting for shared attachments: a binary may be deleted only when no
/// owner (task, page, block, project) still refers to it.
public enum AttachmentLifecycle {
    public struct Ref: Hashable, Sendable {
        public let attachmentID: UUID
        public let ownerID: UUID
        public init(attachmentID: UUID, ownerID: UUID) { self.attachmentID = attachmentID; self.ownerID = ownerID }
    }

    /// Attachments that become unreferenced after removing `removed` refs from `all`.
    public static func orphans(afterRemoving removed: Set<Ref>, from all: Set<Ref>) -> Set<UUID> {
        let remaining = all.subtracting(removed)
        let stillUsed = Set(remaining.map(\.attachmentID))
        return Set(removed.map(\.attachmentID)).subtracting(stillUsed)
    }
}
