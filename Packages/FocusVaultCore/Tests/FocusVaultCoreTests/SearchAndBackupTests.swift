import Foundation
import Testing
@testable import FocusVaultCore

@Suite struct SearchIndexTests {
    @Test func matchExpressionIsInjectionSafe() {
        #expect(SearchIndex.matchExpression(for: "foo bar") == "\"foo\"* \"bar\"*")
        #expect(SearchIndex.matchExpression(for: "\"; DROP TABLE docs; -- NEAR(") == "\"DROP\"* \"TABLE\"* \"docs\"* \"NEAR\"*")
        #expect(SearchIndex.matchExpression(for: "  !!  ") == nil)
    }

    @Test func indexSearchUpdateDelete() async throws {
        let index = try SearchIndex(url: nil)
        let task = UUID(), page = UUID(), file = UUID()
        try await index.upsert(SearchDocument(id: task, kind: .task, title: "Calibrate oscilloscope", body: "Use SCPI commands"))
        try await index.upsert(SearchDocument(id: page, kind: .page, title: "Lab notes", body: "The oscilloscope trigger level was 2 V", tags: "lab hardware"))
        try await index.upsert(SearchDocument(id: file, kind: .attachment, title: "manual.pdf", body: "Programming guide", parentID: page))

        let hits = try await index.search("oscillo")
        #expect(Set(hits.map(\.id)) == [task, page])
        #expect(hits.first?.id == task)   // title matches rank above body matches

        let pagesOnly = try await index.search("oscillo", kinds: [.page])
        #expect(pagesOnly.map(\.id) == [page])
        #expect(pagesOnly.first?.snippet.contains(SearchHit.highlightStart) == true)

        #expect(try await index.search("hardware").map(\.id) == [page])     // tags are searchable
        #expect(try await index.search("manual").first?.parentID == page)

        // Edit: old text disappears, new text is found.
        try await index.upsert(SearchDocument(id: task, kind: .task, title: "Calibrate multimeter"))
        #expect(try await index.search("oscillo").map(\.id) == [page])
        #expect(try await index.search("multimeter").map(\.id) == [task])

        // Unchanged upsert is skipped.
        #expect(try await index.upsert(SearchDocument(id: task, kind: .task, title: "Calibrate multimeter")) == false)

        // Archive hides by default.
        try await index.upsert(SearchDocument(id: page, kind: .page, title: "Lab notes", body: "oscilloscope", isArchived: true))
        #expect(try await index.search("oscilloscope").isEmpty)
        #expect(try await index.search("oscilloscope", includeArchived: true).map(\.id) == [page])

        // Delete and prune.
        try await index.remove(id: task)
        #expect(try await index.search("multimeter").isEmpty)
        #expect(try await index.prune(keeping: [page]) == 1)
        #expect(try await index.count() == 1)
    }

    @Test func diacriticsAndCaseInsensitive() async throws {
        let index = try SearchIndex(url: nil)
        let id = UUID()
        try await index.upsert(SearchDocument(id: id, kind: .page, title: "Café Résumé"))
        #expect(try await index.search("cafe resume").map(\.id) == [id])
        #expect(try await index.search("CAFÉ").map(\.id) == [id])
    }

    @Test func persistsAcrossReopen() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fv-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let id = UUID()
        do {
            let index = try SearchIndex(url: url)
            try await index.upsert(SearchDocument(id: id, kind: .project, title: "Apollo"))
        }
        let reopened = try SearchIndex(url: url)
        #expect(try await reopened.search("apollo").map(\.id) == [id])
    }

    @Test func highlightSegments() {
        let s = SearchHit.segments("a \u{2}b\u{3} c")
        #expect(s.map(\.text) == ["a ", "b", " c"])
        #expect(s.map(\.highlighted) == [false, true, false])
    }
}

@Suite struct BackupContainerTests {
    let fm = FileManager.default

    func tempDir() throws -> URL {
        let u = fm.temporaryDirectory.appendingPathComponent("fvb-\(UUID())")
        try fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func makeBackup(in dir: URL) throws -> (URL, Data) {
        let big = Data((0..<2_500_000).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        let src = dir.appendingPathComponent("big.bin")
        try big.write(to: src)
        let url = dir.appendingPathComponent("test.\(BackupContainer.fileExtension)")
        let w = try BackupWriter(url: url)
        try w.addData(Data("{\"tasks\":[]}".utf8), as: "data.json")
        try w.addFile(at: src, as: "Attachments/ab/big.bin")
        let m = try w.finish(manifest: BackupManifest(dataSchemaVersion: 1, appVersion: "1.0", counts: ["tasks": 0]))
        #expect(m.entries.count == 2)
        return (url, big)
    }

    @Test func roundTrip() throws {
        let dir = try tempDir(); defer { try? fm.removeItem(at: dir) }
        let (url, big) = try makeBackup(in: dir)
        #expect(try BackupReader.peekManifest(at: url).appVersion == "1.0")
        let staging = dir.appendingPathComponent("staging")
        let m = try BackupReader.extractAndVerify(from: url, into: staging, supportedSchemaVersion: 1)
        #expect(m.counts["tasks"] == 0)
        #expect(try Data(contentsOf: staging.appendingPathComponent("Attachments/ab/big.bin")) == big)
        #expect(try String(contentsOf: staging.appendingPathComponent("data.json"), encoding: .utf8) == "{\"tasks\":[]}")
    }

    @Test func rejectsCorruption() throws {
        let dir = try tempDir(); defer { try? fm.removeItem(at: dir) }
        let (url, _) = try makeBackup(in: dir)
        var bytes = try Data(contentsOf: url)
        bytes[200_000] ^= 0xFF
        let corrupt = dir.appendingPathComponent("corrupt.focusvaultbackup")
        try bytes.write(to: corrupt)
        #expect(throws: BackupError.self) {
            try BackupReader.extractAndVerify(from: corrupt, into: dir.appendingPathComponent("s1"), supportedSchemaVersion: 1)
        }
    }

    @Test func rejectsTruncation() throws {
        let dir = try tempDir(); defer { try? fm.removeItem(at: dir) }
        let (url, _) = try makeBackup(in: dir)
        let bytes = try Data(contentsOf: url)
        let cut = dir.appendingPathComponent("cut.focusvaultbackup")
        try bytes.prefix(bytes.count - 40).write(to: cut)
        #expect(throws: BackupError.truncated) {
            try BackupReader.extractAndVerify(from: cut, into: dir.appendingPathComponent("s2"), supportedSchemaVersion: 1)
        }
    }

    @Test func rejectsNewerSchemaAndNonBackups() throws {
        let dir = try tempDir(); defer { try? fm.removeItem(at: dir) }
        let (url, _) = try makeBackup(in: dir)
        #expect(throws: BackupError.unsupportedSchema(found: 1, supported: 0)) {
            try BackupReader.extractAndVerify(from: url, into: dir.appendingPathComponent("s3"), supportedSchemaVersion: 0)
        }
        let junk = dir.appendingPathComponent("junk")
        try Data("hello world, definitely not a backup".utf8).write(to: junk)
        #expect(throws: BackupError.notABackup) {
            try BackupReader.extractAndVerify(from: junk, into: dir.appendingPathComponent("s4"), supportedSchemaVersion: 1)
        }
    }

    @Test func rejectsPathTraversalEntries() throws {
        let dir = try tempDir(); defer { try? fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("evil.focusvaultbackup")
        let w = try BackupWriter(url: url)
        try w.addData(Data("x".utf8), as: "../../escaped.txt")
        try w.finish(manifest: BackupManifest(dataSchemaVersion: 1, appVersion: "1"))
        #expect(throws: BackupError.unsafePath("../../escaped.txt")) {
            try BackupReader.extractAndVerify(from: url, into: dir.appendingPathComponent("s5"), supportedSchemaVersion: 1)
        }
        #expect(!fm.fileExists(atPath: dir.deletingLastPathComponent().appendingPathComponent("escaped.txt").path))
    }
}
