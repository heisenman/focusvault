import Foundation
import Testing
@testable import FocusVaultCore

@Suite struct ChecksumTests {
    @Test func knownVectors() {
        #expect(Checksum.sha256Hex(Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(Checksum.sha256Hex(Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(Checksum.sha256Hex(Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
                == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test func streamingMatchesOneShot() throws {
        let data = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var h = SHA256Hasher()
        for chunk in stride(from: 0, to: data.count, by: 777) { h.update(data[chunk..<min(chunk + 777, data.count)]) }
        let incremental = Checksum.hex(h.finalize())
        #expect(try Checksum.sha256Hex(fileAt: url) == Checksum.sha256Hex(data))
        #expect(incremental == Checksum.sha256Hex(data))
    }
}

@Suite struct FileSafetyTests {
    let root = URL(fileURLWithPath: "/tmp/fv-root")

    @Test func rejectsTraversal() {
        for bad in ["../etc/passwd", "Attachments/../../x", "/abs/path", "", "a/./b", "a\0b"] {
            #expect(throws: FileSafetyError.self) { try FileSafety.resolve(relativePath: bad, under: root) }
        }
        #expect((try? FileSafety.resolve(relativePath: "Attachments/ab/file.pdf", under: root))?.path == "/tmp/fv-root/Attachments/ab/file.pdf")
    }

    @Test func storagePathIgnoresHostileNames() {
        let id = UUID(uuidString: "ABCDEF00-0000-0000-0000-000000000000")!
        #expect(FileSafety.storagePath(for: id, originalName: "../../evil.PDF", area: .attachments)
                == "Attachments/ab/abcdef00-0000-0000-0000-000000000000.pdf")
        #expect(FileSafety.storagePath(for: id, originalName: "noext", area: .images).hasSuffix("0000"))
        #expect(FileSafety.safeExtension(for: "x.p$f") == "")
    }

    @Test func displayNames() {
        #expect(FileSafety.sanitizedDisplayName("dir/sub/Report Q1.pdf") == "Report Q1.pdf")
        #expect(FileSafety.sanitizedDisplayName("..hidden") == "hidden")
        #expect(FileSafety.sanitizedDisplayName("   ") == "Untitled")
        #expect(FileSafety.sanitizedDisplayName(String(repeating: "a", count: 300) + ".pdf").count == 200)
    }

    @Test func importValidation() {
        #expect(throws: FileSafetyError.blockedType("exe")) { try FileSafety.validateImport(name: "x.exe", byteSize: 1) }
        #expect(throws: FileSafetyError.self) { try FileSafety.validateImport(name: "x.pdf", byteSize: 10, limit: 5) }
        #expect(throws: Never.self) { try FileSafety.validateImport(name: "x.pdf", byteSize: 10) }
    }

    @Test func sharedAttachmentIsNotOrphanedWhileReferenced() {
        let file = UUID(), pageA = UUID(), pageB = UUID()
        let refA = AttachmentLifecycle.Ref(attachmentID: file, ownerID: pageA)
        let refB = AttachmentLifecycle.Ref(attachmentID: file, ownerID: pageB)
        #expect(AttachmentLifecycle.orphans(afterRemoving: [refA], from: [refA, refB]).isEmpty)
        #expect(AttachmentLifecycle.orphans(afterRemoving: [refA, refB], from: [refA, refB]) == [file])
    }

    @Test func backupExclusionPolicy() {
        #expect(StorageArea.thumbnails.excludedFromDeviceBackup)
        #expect(!StorageArea.attachments.excludedFromDeviceBackup)
        #expect(!StorageArea.store.excludedFromDeviceBackup)
    }
}
