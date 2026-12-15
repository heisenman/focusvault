import Foundation

/// The `.focusvaultbackup` container: a simple, documented, streaming archive format.
/// See docs/BACKUP_FORMAT.md. iOS has no public unzip API, so rather than add a dependency
/// we use this format, which any language can read in ~50 lines.
///
///     magic        8 bytes  "FVBACKUP"
///     version      UInt16 BE  (= 1)
///     entries…     tag 0x01, pathLen UInt32 BE, path UTF-8, size UInt64 BE, bytes
///     trailer      tag 0xFF, 32-byte SHA-256 of every byte before the trailer
///
/// `manifest.json` is always the last entry; it lists every other entry with size and SHA-256.
public enum BackupContainer {
    public static let magic = Array("FVBACKUP".utf8)
    public static let formatVersion: UInt16 = 1
    public static let manifestPath = "manifest.json"
    public static let fileExtension = "focusvaultbackup"
    static let entryTag: UInt8 = 0x01
    static let trailerTag: UInt8 = 0xFF
    static let maxPathLength: UInt32 = 1024
}

public struct BackupManifest: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public var path: String
        public var size: Int64
        public var sha256: String
    }

    public var formatVersion: Int
    /// Version of the structured data schema inside `data.json`.
    public var dataSchemaVersion: Int
    public var appVersion: String
    public var createdAt: Date
    public var isEncrypted: Bool
    public var entries: [Entry]
    public var counts: [String: Int]

    public init(dataSchemaVersion: Int, appVersion: String, createdAt: Date = Date(),
                isEncrypted: Bool = false, entries: [Entry] = [], counts: [String: Int] = [:]) {
        self.formatVersion = Int(BackupContainer.formatVersion)
        self.dataSchemaVersion = dataSchemaVersion
        self.appVersion = appVersion
        self.createdAt = createdAt
        self.isEncrypted = isEncrypted
        self.entries = entries
        self.counts = counts
    }

    public var totalSize: Int64 { entries.reduce(0) { $0 + $1.size } }
}

public enum BackupError: Error, Equatable, LocalizedError {
    case notABackup
    case unsupportedFormat(Int)
    case unsupportedSchema(found: Int, supported: Int)
    case truncated
    case checksumMismatch(String)
    case archiveChecksumMismatch
    case missingManifest
    case manifestMismatch(String)
    case unsafePath(String)
    case insufficientSpace(needed: Int64, available: Int64)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .notABackup: "This file is not a FocusVault backup."
        case .unsupportedFormat(let v): "This backup uses format version \(v), which this version of FocusVault can't read. Update the app and try again."
        case .unsupportedSchema(let found, let supported): "This backup was made by a newer FocusVault (data version \(found), this app supports up to \(supported)). Update the app and try again."
        case .truncated: "The backup file is incomplete. It may have been cut off while copying."
        case .checksumMismatch(let p): "The backup is damaged (\(p) failed its integrity check). Nothing was changed."
        case .archiveChecksumMismatch: "The backup is damaged and failed its integrity check. Nothing was changed."
        case .missingManifest: "The backup is missing its manifest. Nothing was changed."
        case .manifestMismatch(let p): "The backup's contents don't match its manifest (\(p)). Nothing was changed."
        case .unsafePath(let p): "The backup contains an invalid file path (\(p)). Nothing was changed."
        case .insufficientSpace(let n, let a):
            "Not enough free space to restore. Needed \(ByteCountFormatter.string(fromByteCount: n, countStyle: .file)), available \(ByteCountFormatter.string(fromByteCount: a, countStyle: .file))."
        case .io(let m): "Backup file error: \(m)"
        }
    }
}

/// Streams entries into a container file. Each file is copied in chunks.
public final class BackupWriter {
    private let handle: FileHandle
    private var hasher = SHA256Hasher()
    private var entries: [BackupManifest.Entry] = []
    private var finished = false

    public init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        guard let h = FileHandle(forWritingAtPath: url.path) else { throw BackupError.io("Can't create \(url.lastPathComponent)") }
        handle = h
        var header = BackupContainer.magic
        header += withUnsafeBytes(of: BackupContainer.formatVersion.bigEndian, Array.init)
        try write(header)
    }

    deinit { try? handle.close() }

    public func addFile(at source: URL, as path: String) throws {
        guard path != BackupContainer.manifestPath else { throw BackupError.unsafePath(path) }
        let size = Int64((try FileManager.default.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.int64Value ?? 0)
        try writeEntryHeader(path: path, size: size)
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }
        var fileHasher = SHA256Hasher()
        var written: Int64 = 0
        while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
            fileHasher.update(chunk)
            try write(chunk)
            written += Int64(chunk.count)
        }
        guard written == size else { throw BackupError.io("\(source.lastPathComponent) changed while being backed up") }
        entries.append(.init(path: path, size: size, sha256: Checksum.hex(fileHasher.finalize())))
    }

    public func addData(_ data: Data, as path: String) throws {
        guard path != BackupContainer.manifestPath else { throw BackupError.unsafePath(path) }
        try writeEntryHeader(path: path, size: Int64(data.count))
        try write(data)
        entries.append(.init(path: path, size: Int64(data.count), sha256: Checksum.sha256Hex(data)))
    }

    /// Writes the manifest (with entries filled in) and the trailer. Returns the final manifest.
    @discardableResult
    public func finish(manifest: BackupManifest) throws -> BackupManifest {
        guard !finished else { return manifest }
        var m = manifest
        m.entries = entries
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(m)
        try writeEntryHeader(path: BackupContainer.manifestPath, size: Int64(data.count))
        try write(data)
        let digest = hasher.finalize()
        try handle.write(contentsOf: [BackupContainer.trailerTag] + digest)
        try handle.synchronize()
        try handle.close()
        finished = true
        return m
    }

    private func writeEntryHeader(path: String, size: Int64) throws {
        let p = Array(path.utf8)
        guard !p.isEmpty, UInt32(p.count) <= BackupContainer.maxPathLength else { throw BackupError.unsafePath(path) }
        var h: [UInt8] = [BackupContainer.entryTag]
        h += withUnsafeBytes(of: UInt32(p.count).bigEndian, Array.init)
        h += p
        h += withUnsafeBytes(of: UInt64(size).bigEndian, Array.init)
        try write(h)
    }

    private func write(_ bytes: some DataProtocol) throws {
        hasher.update(bytes)
        try handle.write(contentsOf: Data(bytes))
    }
}

/// Reads and fully verifies a container, extracting into a staging directory.
/// Nothing outside `stagingDirectory` is ever written, and the caller only swaps data in
/// after `extractAndVerify` returns successfully.
public enum BackupReader {
    public static func extractAndVerify(from url: URL, into stagingDirectory: URL,
                                        supportedSchemaVersion: Int) throws -> BackupManifest {
        let fm = FileManager.default
        try fm.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        guard let handle = FileHandle(forReadingAtPath: url.path) else { throw BackupError.io("Can't open backup") }
        defer { try? handle.close() }
        var hasher = SHA256Hasher()

        func read(_ n: Int) throws -> Data {
            guard let d = try handle.read(upToCount: n), d.count == n else { throw BackupError.truncated }
            return d
        }
        func readHashed(_ n: Int) throws -> Data { let d = try read(n); hasher.update(d); return d }

        let header = try? readHashed(10)
        guard let header, Array(header.prefix(8)) == BackupContainer.magic else { throw BackupError.notABackup }
        let version = UInt16(header[8]) << 8 | UInt16(header[9])
        guard version == BackupContainer.formatVersion else { throw BackupError.unsupportedFormat(Int(version)) }

        var actual: [String: (size: Int64, sha: String)] = [:]
        var manifestData: Data?
        while true {
            let tag = try read(1)[0]
            if tag == BackupContainer.trailerTag {
                let expected = try read(32)
                guard Array(expected) == hasher.finalize() else { throw BackupError.archiveChecksumMismatch }
                break
            }
            guard tag == BackupContainer.entryTag else { throw BackupError.notABackup }
            hasher.update([tag])
            let lenBytes = try readHashed(4)
            let len = lenBytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            guard len > 0, len <= BackupContainer.maxPathLength else { throw BackupError.unsafePath("length \(len)") }
            guard let path = String(data: try readHashed(Int(len)), encoding: .utf8) else { throw BackupError.unsafePath("non-UTF-8") }
            let size = try readHashed(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            guard size < UInt64(Int64.max) else { throw BackupError.truncated }
            guard actual[path] == nil else { throw BackupError.manifestMismatch("duplicate \(path)") }

            if path == BackupContainer.manifestPath {
                guard size < 64 << 20 else { throw BackupError.manifestMismatch("manifest too large") }
                manifestData = try readHashed(Int(size))
                actual[path] = (Int64(size), "")
                continue
            }
            let dest: URL
            do { dest = try FileSafety.resolve(relativePath: path, under: stagingDirectory) }
            catch { throw BackupError.unsafePath(path) }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: dest.path, contents: nil)
            guard let out = FileHandle(forWritingAtPath: dest.path) else { throw BackupError.io("Can't write \(path)") }
            var fileHasher = SHA256Hasher()
            var remaining = size
            do {
                while remaining > 0 {
                    let chunk = try readHashed(Int(min(remaining, 1 << 20)))
                    fileHasher.update(chunk)
                    try out.write(contentsOf: chunk)
                    remaining -= UInt64(chunk.count)
                }
                try out.close()
            } catch {
                try? out.close()
                throw error
            }
            actual[path] = (Int64(size), Checksum.hex(fileHasher.finalize()))
        }
        if try handle.read(upToCount: 1).map({ !$0.isEmpty }) ?? false {
            throw BackupError.manifestMismatch("data after trailer")
        }

        guard let manifestData else { throw BackupError.missingManifest }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(BackupManifest.self, from: manifestData) else { throw BackupError.missingManifest }
        guard manifest.dataSchemaVersion <= supportedSchemaVersion else {
            throw BackupError.unsupportedSchema(found: manifest.dataSchemaVersion, supported: supportedSchemaVersion)
        }
        actual.removeValue(forKey: BackupContainer.manifestPath)
        guard manifest.entries.count == actual.count else { throw BackupError.manifestMismatch("entry count") }
        for e in manifest.entries {
            guard let a = actual[e.path] else { throw BackupError.manifestMismatch(e.path) }
            guard a.size == e.size, a.sha == e.sha256 else { throw BackupError.checksumMismatch(e.path) }
        }
        return manifest
    }

    /// Reads only the manifest (for showing backup details before restoring). Still verifies
    /// the structure, but skips per-file hashing.
    public static func peekManifest(at url: URL) throws -> BackupManifest {
        guard let handle = FileHandle(forReadingAtPath: url.path) else { throw BackupError.io("Can't open backup") }
        defer { try? handle.close() }
        func read(_ n: Int) throws -> Data {
            guard let d = try handle.read(upToCount: n), d.count == n else { throw BackupError.truncated }
            return d
        }
        let header = try? read(10)
        guard let header, Array(header.prefix(8)) == BackupContainer.magic else { throw BackupError.notABackup }
        while true {
            let tag = try read(1)[0]
            guard tag == BackupContainer.entryTag else { throw BackupError.missingManifest }
            let len = try read(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            guard len > 0, len <= BackupContainer.maxPathLength else { throw BackupError.unsafePath("length") }
            let path = String(decoding: try read(Int(len)), as: UTF8.self)
            let size = try read(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            if path == BackupContainer.manifestPath {
                let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
                guard size < 64 << 20, let m = try? decoder.decode(BackupManifest.self, from: try read(Int(size))) else {
                    throw BackupError.missingManifest
                }
                return m
            }
            try handle.seek(toOffset: try handle.offset() + size)
        }
    }
}
