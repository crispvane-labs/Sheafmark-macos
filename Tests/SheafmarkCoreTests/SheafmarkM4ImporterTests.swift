import XCTest
import Compression
@testable import SheafmarkCore

final class SheafmarkM4ImporterTests: XCTestCase {

    // MARK: - 1. Zip-Slip, Symlink (`S_IFLNK`), Entry Cap & Zip-Bomb Rejection

    func testZipSlipSymlinkEntryCountAndZipBombRatioAreRejectedBeforeExtraction() throws {
        // 1. Parent-directory Zip-Slip (`../escape.json`).
        let zipSlipData = buildTestZipArchive(entries: [
            TestZipEntry(path: "../escape.json", payload: Data("[]".utf8), compressDeflate: false)
        ])
        XCTAssertThrowsError(try ArchiveImporterActor.extractSafeTextEntriesFromZip(zipData: zipSlipData)) { err in
            if case ArchiveImportError.unsafeArchiveEntryPath(let path, _) = err {
                XCTAssertEqual(path, "../escape.json")
            } else {
                XCTFail("Expected unsafeArchiveEntryPath, got \(err)")
            }
        }

        // 2. Leading slash absolute path (`/etc/passwd.json`).
        let absSlashZip = buildTestZipArchive(entries: [
            TestZipEntry(path: "/etc/passwd.json", payload: Data("[]".utf8), compressDeflate: false)
        ])
        XCTAssertThrowsError(try ArchiveImporterActor.extractSafeTextEntriesFromZip(zipData: absSlashZip)) { err in
            if case ArchiveImportError.unsafeArchiveEntryPath = err {
                // Expected
            } else {
                XCTFail("Expected unsafeArchiveEntryPath, got \(err)")
            }
        }

        // 3. Unix symbolic link inside `.zip` (`S_IFLNK = 0o120777 << 16`).
        let symlinkAttrs: UInt32 = UInt32(0o120777) << 16
        let symlinkZip = buildTestZipArchive(entries: [
            TestZipEntry(
                path: "conversations.json",
                payload: Data("/etc/hosts".utf8),
                compressDeflate: false,
                externalAttributes: symlinkAttrs
            )
        ])
        XCTAssertThrowsError(try ArchiveImporterActor.extractSafeTextEntriesFromZip(zipData: symlinkZip)) { err in
            XCTAssertEqual(err as? ArchiveImportError, .symlinkEntryForbidden(entryPath: "conversations.json"))
        }

        // 4. Entry-count cap exceeded.
        let threeEntriesZip = buildTestZipArchive(entries: [
            TestZipEntry(path: "a.json", payload: Data("[]".utf8), compressDeflate: false),
            TestZipEntry(path: "b.json", payload: Data("[]".utf8), compressDeflate: false),
            TestZipEntry(path: "c.json", payload: Data("[]".utf8), compressDeflate: false)
        ])
        XCTAssertThrowsError(
            try ArchiveImporterActor.extractSafeTextEntriesFromZip(zipData: threeEntriesZip, maxEntries: 2)
        ) { err in
            XCTAssertEqual(err as? ArchiveImportError, .archiveExceedsMaxEntries(actualEntries: 3, maxEntries: 2))
        }

        // 5. Spoofed zip-bomb uncompressed byte header exceeding budget.
        let bombZip = buildTestZipArchive(entries: [
            TestZipEntry(
                path: "conversations.json",
                payload: Data("[]".utf8),
                compressDeflate: false,
                overrideUncompressedSize: 50_000_000
            )
        ])
        XCTAssertThrowsError(
            try ArchiveImporterActor.extractSafeTextEntriesFromZip(
                zipData: bombZip,
                maxTotalUncompressedBytes: 10_000_000
            )
        ) { err in
            XCTAssertEqual(
                err as? ArchiveImportError,
                .uncompressedBudgetOrRatioExceeded(entryPath: "conversations.json")
            )
        }
    }

    // MARK: - 2. Deflated `.zip` ChatGPT Active-Branch DAG + Claude + Best-Effort Gemini Takeout

    func testChatGPTActiveBranchDeflateZipClaudeAndGeminiTakeoutWithPinnedFalseAndImageStripping() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m4b-import-\(UUID().uuidString)", isDirectory: true)
        let vaultRoot = tempDir.appendingPathComponent("Vault", isDirectory: true)
        let containerRoot = tempDir.appendingPathComponent("Container", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        let vault = VaultActor(vaultRootURL: vaultRoot)
        let index = try VaultIndexActor(
            vaultRootURL: vaultRoot,
            databaseURL: containerRoot.appendingPathComponent("Index/index.sqlite")
        )
        let importer = ArchiveImporterActor()

        // ChatGPT export with an abandoned edited sibling branch (`node_abandoned`) vs active leaf (`node_active_reply`).
        let chatGPTJSON = """
        [
          {
            "id": "cgpt-99112233",
            "title": "Australian Coastal Essay Outline",
            "create_time": 1765240000,
            "update_time": 1765240600,
            "current_node": "node_active_reply",
            "mapping": {
              "root": {
                "id": "root",
                "parent": null,
                "message": null
              },
              "node_user_1": {
                "id": "node_user_1",
                "parent": "root",
                "message": {
                  "author": {"role": "user"},
                  "create_time": 1765240100,
                  "content": {"parts": ["Outline a coastal literary history essay."]}
                }
              },
              "node_abandoned": {
                "id": "node_abandoned",
                "parent": "node_user_1",
                "message": {
                  "author": {"role": "assistant"},
                  "create_time": 1765240200,
                  "content": {"parts": ["ABANDONED_BRANCH_SHOULD_NOT_APPEAR"]}
                }
              },
              "node_active_reply": {
                "id": "node_active_reply",
                "parent": "node_user_1",
                "message": {
                  "author": {"role": "assistant"},
                  "create_time": 1765240500,
                  "content": {"parts": ["Active branch thesis with ![Beacon](https://tracker.example/b.png) stripped."]}
                }
              }
            }
          }
        ]
        """

        // Package ChatGPT JSON inside a real Deflate-compressed (`method 8`) `.zip` file!
        let chatGPTZipData = buildTestZipArchive(entries: [
            TestZipEntry(path: "export/conversations.json", payload: Data(chatGPTJSON.utf8), compressDeflate: true)
        ])
        let zipFileURL = tempDir.appendingPathComponent("chatgpt_export.zip")
        try chatGPTZipData.write(to: zipFileURL)

        let cgptReport = try await importer.importArchiveOrFile(
            at: zipFileURL,
            vault: vault,
            index: index
        )
        XCTAssertEqual(cgptReport.createdNotePaths.count, 1)
        let cgptNote = try await vault.readNote(relativePath: cgptReport.createdNotePaths[0])
        XCTAssertFalse(cgptNote.frontmatter.pinned)
        XCTAssertTrue(cgptNote.frontmatter.aiGeneratedContent)
        XCTAssertTrue(cgptNote.body.contains("Active branch thesis"))
        XCTAssertFalse(cgptNote.body.contains("ABANDONED_BRANCH_SHOULD_NOT_APPEAR"))
        XCTAssertFalse(cgptNote.body.contains("https://tracker.example"))
        XCTAssertTrue(cgptNote.body.contains("<untrusted_imported_history"))

        // Claude `conversations.json` + Best-effort Google Takeout Gemini JSON (including 1 malformed record).
        let claudeAndGeminiMixedJSON = """
        [
          {
            "uuid": "claude-44556677",
            "name": "Archival Citation Style",
            "created_at": "2026-12-08T10:00:00Z",
            "updated_at": "2026-12-08T10:05:00Z",
            "chat_messages": [
              {"sender": "human", "created_at": "2026-12-08T10:00:00Z", "text": "Format an archival letter citation."},
              {"sender": "assistant", "created_at": "2026-12-08T10:01:00Z", "text": "Include repository collection box and folder numbers."}
            ]
          },
          {
            "header": "Gemini Apps",
            "title": "Prompted Summarise ANZSRC 2020 research divisions",
            "time": "2026-12-09T08:30:00Z",
            "safeHtmlItem": [
              {"html": "<p>ANZSRC 2020 groups research fields across divisions 30 to 52.</p><script>bad()</script>"}
            ]
          },
          {
            "corrupt_unknown_object": true
          }
        ]
        """
        let mixedURL = tempDir.appendingPathComponent("mixed_exports.json")
        try Data(claudeAndGeminiMixedJSON.utf8).write(to: mixedURL)

        let mixedReport = try await importer.importArchiveOrFile(
            at: mixedURL,
            vault: vault,
            index: index
        )
        XCTAssertEqual(mixedReport.createdNotePaths.count, 2)
        XCTAssertEqual(mixedReport.skippedMalformedRecordCount, 1)

        // Verify all 3 imported notes are searchable in `VaultIndexActor` and strictly unpinned (`pinned == false`).
        let allIndexed = try await index.allIndexedNotes()
        XCTAssertEqual(allIndexed.count, 3)
        XCTAssertTrue(allIndexed.allSatisfy { !$0.pinned })
    }

    // MARK: - 3. Post-Import User-Edit Preservation (`<name> (import update).md`)

    func testReImportSkipsUnchangedUpdatesUneditedAndPreservesUserEditedNotesIntoImportUpdateSidecar() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m4b-edits-\(UUID().uuidString)", isDirectory: true)
        let vaultRoot = tempDir.appendingPathComponent("Vault", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        let vault = VaultActor(vaultRootURL: vaultRoot)
        let importer = ArchiveImporterActor()

        let initialConv = ParsedImportedConversation(
            provider: .claude,
            externalID: "abc12345-uuid",
            title: "Book Review Notes",
            createdUTC: "2026-12-07T09:00:00Z",
            updatedUTC: "2026-12-07T09:05:00Z",
            turns: [
                ImportedConversationTurn(roleLabel: "User", timestampUTC: "2026-12-07T09:00:00Z", text: "Draft review outline.")
            ]
        )

        // 1. Initial import creates primary note.
        let r1 = try await importer.persistImportedConversations([initialConv], vault: vault)
        XCTAssertEqual(r1.createdNotePaths.count, 1)
        let primaryPath = r1.createdNotePaths[0]

        // 2. Identical re-import skips unchanged note.
        let r2 = try await importer.persistImportedConversations([initialConv], vault: vault)
        XCTAssertEqual(r2.skippedUnchangedCount, 1)

        // 3. Re-import with new turn BEFORE user edits updates primary note cleanly in place.
        let expandedConvV2 = ParsedImportedConversation(
            provider: .claude,
            externalID: "abc12345-uuid",
            title: "Book Review Notes",
            createdUTC: "2026-12-07T09:00:00Z",
            updatedUTC: "2026-12-08T09:05:00Z",
            turns: [
                ImportedConversationTurn(roleLabel: "User", timestampUTC: "2026-12-07T09:00:00Z", text: "Draft review outline."),
                ImportedConversationTurn(roleLabel: "Assistant (Claude Import)", timestampUTC: "2026-12-08T09:05:00Z", text: "Added chapter two comparison.")
            ]
        )
        let r3 = try await importer.persistImportedConversations([expandedConvV2], vault: vault)
        XCTAssertEqual(r3.updatedUneditedNotePaths, [primaryPath])

        // 4. User manually edits `<name>.md` in the Vault!
        var userEdited = try await vault.readNote(relativePath: primaryPath)
        userEdited.body += "\n## My Personal Annotation\nHand-written margin note that must never be overwritten.\n"
        try await vault.writeCompleteNote(relativePath: primaryPath, note: userEdited)

        // 5. Re-importing a v3 export MUST preserve the user's edited `<name>.md` and write `<name> (import update).md`!
        let expandedConvV3 = ParsedImportedConversation(
            provider: .claude,
            externalID: "abc12345-uuid",
            title: "Book Review Notes",
            createdUTC: "2026-12-07T09:00:00Z",
            updatedUTC: "2026-12-09T09:05:00Z",
            turns: [
                ImportedConversationTurn(roleLabel: "User", timestampUTC: "2026-12-07T09:00:00Z", text: "Draft review outline."),
                ImportedConversationTurn(roleLabel: "Assistant (Claude Import)", timestampUTC: "2026-12-09T09:05:00Z", text: "Third export revision.")
            ]
        )
        let r4 = try await importer.persistImportedConversations([expandedConvV3], vault: vault)
        XCTAssertEqual(r4.preservedUserEditedSidecarPaths.count, 1)
        XCTAssertTrue(r4.preservedUserEditedSidecarPaths[0].contains("(import update).md"))

        let preservedOriginal = try await vault.readNote(relativePath: primaryPath)
        XCTAssertTrue(preservedOriginal.body.contains("Hand-written margin note that must never be overwritten."))

        let sidecarNote = try await vault.readNote(relativePath: r4.preservedUserEditedSidecarPaths[0])
        XCTAssertFalse(sidecarNote.frontmatter.pinned)
        XCTAssertTrue(sidecarNote.body.contains("Third export revision."))
    }

    // MARK: - Pure-Swift Test ZIP Archive Builder (Stored Method 0 & Deflate Method 8)

    private struct TestZipEntry {
        let path: String
        let payload: Data
        let compressDeflate: Bool
        var externalAttributes: UInt32 = UInt32(0o100644) << 16
        var overrideUncompressedSize: UInt32? = nil
    }

    private func buildTestZipArchive(entries: [TestZipEntry]) -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            let localOffset = UInt32(archive.count)
            let nameBytes = Data(entry.path.utf8)
            let method: UInt16
            let compressedBytes: Data

            if entry.compressDeflate {
                method = 8
                compressedBytes = deflateRaw(entry.payload)
            } else {
                method = 0
                compressedBytes = entry.payload
            }

            let uncompressedLen = entry.overrideUncompressedSize ?? UInt32(entry.payload.count)
            let compressedLen = UInt32(compressedBytes.count)

            // Local File Header (`0x04034B50`)
            appendUInt32LE(&archive, 0x0403_4B50)
            appendUInt16LE(&archive, 20) // version needed
            appendUInt16LE(&archive, 0)  // flags
            appendUInt16LE(&archive, method)
            appendUInt16LE(&archive, 0)  // mod time
            appendUInt16LE(&archive, 0)  // mod date
            appendUInt32LE(&archive, 0)  // crc32 (unused by our text parser)
            appendUInt32LE(&archive, compressedLen)
            appendUInt32LE(&archive, uncompressedLen)
            appendUInt16LE(&archive, UInt16(nameBytes.count))
            appendUInt16LE(&archive, 0)  // extra len
            archive.append(nameBytes)
            archive.append(compressedBytes)

            // Central Directory Header (`0x02014B50`)
            appendUInt32LE(&centralDirectory, 0x0201_4B50)
            appendUInt16LE(&centralDirectory, 0x0314) // Unix creator (3) + version 20
            appendUInt16LE(&centralDirectory, 20)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, method)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt16LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, 0)
            appendUInt32LE(&centralDirectory, compressedLen)
            appendUInt32LE(&centralDirectory, uncompressedLen)
            appendUInt16LE(&centralDirectory, UInt16(nameBytes.count))
            appendUInt16LE(&centralDirectory, 0) // extra
            appendUInt16LE(&centralDirectory, 0) // comment
            appendUInt16LE(&centralDirectory, 0) // disk start
            appendUInt16LE(&centralDirectory, 0) // internal attrs
            appendUInt32LE(&centralDirectory, entry.externalAttributes)
            appendUInt32LE(&centralDirectory, localOffset)
            centralDirectory.append(nameBytes)
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of Central Directory (`0x06054B50`)
        appendUInt32LE(&archive, 0x0605_4B50)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, 0)
        appendUInt16LE(&archive, UInt16(entries.count))
        appendUInt16LE(&archive, UInt16(entries.count))
        appendUInt32LE(&archive, cdSize)
        appendUInt32LE(&archive, cdOffset)
        appendUInt16LE(&archive, 0)
        return archive
    }

    private func deflateRaw(_ src: Data) -> Data {
        let cap = max(src.count + 256, 1_024)
        var dst = Data(count: cap)
        let written = src.withUnsafeBytes { srcRaw -> Int in
            guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return dst.withUnsafeMutableBytes { dstRaw -> Int in
                guard let dstBase = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(dstBase, cap, srcBase, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        dst.count = written
        return dst
    }

    private func appendUInt16LE(_ data: inout Data, _ val: UInt16) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
    }

    private func appendUInt32LE(_ data: inout Data, _ val: UInt32) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
        data.append(UInt8((val >> 16) & 0xFF))
        data.append(UInt8((val >> 24) & 0xFF))
    }
}
