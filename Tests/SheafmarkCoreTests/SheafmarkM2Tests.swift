import XCTest
@testable import SheafmarkCore

final class SheafmarkM2Tests: XCTestCase {

    func testContainerIsolationCloudStubSkipRenameIDPreservationCJKSearchAndDelete() async throws {
        let vaultRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m2-vault-\(UUID().uuidString)", isDirectory: true)
        let containerRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m2-container-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: vaultRoot)
            try? FileManager.default.removeItem(at: containerRoot)
        }
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        // Placing SQLite inside the cloud-synced vault folder must be rejected.
        do {
            _ = try VaultIndexActor(
                vaultRootURL: vaultRoot,
                databaseURL: vaultRoot.appendingPathComponent("bad.sqlite")
            )
            XCTFail("Expected indexInsideVaultForbidden")
        } catch let err as VaultIndexError {
            XCTAssertEqual(err, .indexInsideVaultForbidden)
        }

        let dbURL = containerRoot.appendingPathComponent("Index/index.sqlite")
        let index = try VaultIndexActor(vaultRootURL: vaultRoot, databaseURL: dbURL)

        // Create an unhydrated iCloud placeholder stub (`.icloud`) and two real notes (English + CJK).
        let stubURL = vaultRoot.appendingPathComponent(".2026-01-01_old-note.md.icloud")
        try Data("stub".utf8).write(to: stubURL)

        let vaultWriter = VaultActor(vaultRootURL: vaultRoot)
        let englishNote = try await vaultWriter.beginTurnWrite(
            relativePath: "Projects/Writing/essay_draft.md",
            existingExpectedRevision: nil,
            userPrompt: "# Australian Literary Essay\nPrimary archival thesis on coastal settlement narratives."
        )
        _ = try await vaultWriter.beginTurnWrite(
            relativePath: "Projects/Writing/cjk_notes.md",
            existingExpectedRevision: nil,
            userPrompt: "# 研究筆記\n澳洲國立圖書館檔案與文學結構比較分析。"
        )

        // First scan indexes 2 local notes and skips the 1 `.icloud` stub.
        let scan1 = try await index.scanVault()
        XCTAssertEqual(scan1.indexedOrUpdatedCount, 2)
        XCTAssertEqual(scan1.skippedCloudOnlyStubCount, 1)
        XCTAssertEqual(scan1.unchangedSkippedHashCount, 0)

        // Second immediate scan skips hashing unchanged files (`size + mtime` match).
        let scan2 = try await index.scanVault()
        XCTAssertEqual(scan2.indexedOrUpdatedCount, 0)
        XCTAssertEqual(scan2.unchangedSkippedHashCount, 2)
        XCTAssertEqual(scan2.skippedCloudOnlyStubCount, 1)

        // English proximity NEAR / phrase search (`unicode61`).
        let nearQuery = SearchOperatorParser.parseSearchField("archival AROUND(4) narratives intitle:Literary")
        let enHits = try await index.search(query: nearQuery)
        XCTAssertEqual(enHits.count, 1)
        XCTAssertEqual(enHits.first?.noteID, englishNote.frontmatter.id)

        // CJK substring search (`trigram`).
        let cjkQuery = SearchOperatorParser.parseSearchField("圖書館檔案")
        let cjkHits = try await index.search(query: cjkQuery)
        XCTAssertEqual(cjkHits.count, 1)
        XCTAssertTrue(cjkHits.first?.relativePath.contains("cjk_notes.md") == true)

        // Move/rename file on disk and verify `note_id` UUID survives intact.
        let oldURL = vaultRoot.appendingPathComponent("Projects/Writing/essay_draft.md")
        let movedDir = vaultRoot.appendingPathComponent("Projects/Writing/Essays", isDirectory: true)
        try FileManager.default.createDirectory(at: movedDir, withIntermediateDirectories: true)
        let movedURL = movedDir.appendingPathComponent("renamed_essay.md")
        try FileManager.default.moveItem(at: oldURL, to: movedURL)

        _ = try await index.scanVault()
        let allAfterMove = try await index.allIndexedNotes()
        let movedRecord = allAfterMove.first { $0.noteID == englishNote.frontmatter.id }
        XCTAssertEqual(movedRecord?.relativePath, "Projects/Writing/Essays/renamed_essay.md")
        XCTAssertEqual(allAfterMove.count, 2)

        // Delete Note purges SQLite rows completely.
        try await index.deleteNote(noteID: englishNote.frontmatter.id)
        let afterDeleteHits = try await index.search(query: nearQuery)
        XCTAssertTrue(afterDeleteHits.isEmpty)
    }

    func testScopedSearchOperatorsAndProseNonInterference() {
        // Ordinary prose containing hyphens and OR must produce zero search directives unless prefixed with `search:`.
        let ordinaryProse = """
        Write in short paragraphs - 40-60 words - and compare essays OR memoirs from 2026-12-09.
        """
        XCTAssertTrue(SearchOperatorParser.extractExplicitSearchDirectives(fromProse: ordinaryProse).isEmpty)

        let withDirective = """
        Summarise my recent writing notes.
        search: "coastal settlement" AND (essay OR memoir) -draft bibliograph* intitle:literary inpath:writing filetype:md after:2026-01-01
        """
        let directives = SearchOperatorParser.extractExplicitSearchDirectives(fromProse: withDirective)
        XCTAssertEqual(directives.count, 1)
        let q = directives[0]
        XCTAssertEqual(q.excludedTerms, ["draft"])
        XCTAssertEqual(q.titleFilters, ["literary"])
        XCTAssertEqual(q.pathFilters, ["writing"])
        XCTAssertEqual(q.fileExtensions, ["md"])
        XCTAssertEqual(q.afterDateISO, "2026-01-01")
        XCTAssertTrue(q.fts5MatchExpression?.contains("bibliograph*") == true)
        XCTAssertTrue(q.unsupportedNotices.isEmpty)

        // Unsupported operators must produce explicit user-facing notices.
        let unsupported = SearchOperatorParser.parseSearchField("define:metaphor 2025..2027 *suffix")
        XCTAssertEqual(unsupported.unsupportedNotices.count, 3)
    }

    func testThreeSchemeValidationAndFormulaSafeRFC4180CSVExport() throws {
        let validLCC = MemoryCatalogExporter.validateClassification(scheme: .lcc, candidateCode: "PN")
        XCTAssertEqual(validLCC.code, "PN")
        XCTAssertEqual(validLCC.groupHeading, "Literature (General)")

        let valid1876 = MemoryCatalogExporter.validateClassification(scheme: .decimal1876PD, candidateCode: "820")
        XCTAssertEqual(valid1876.code, "820")

        let validANZSRC = MemoryCatalogExporter.validateClassification(scheme: .anzsrc2020CCBY4, candidateCode: "36")
        XCTAssertEqual(validANZSRC.code, "36")
        XCTAssertEqual(validANZSRC.groupHeading, "Creative Arts and Writing")

        // Invented/hallucinated code must coerce strictly to UNCLASSIFIED.
        let invented = MemoryCatalogExporter.validateClassification(scheme: .lcc, candidateCode: "ZZ9999")
        XCTAssertEqual(invented.code, "UNCLASSIFIED")

        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-csv-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempVault) }

        let olderRow = MemoryCatalogRow(
            noteID: UUID(),
            updatedUTC: "2026-12-08T10:00:00Z",
            classification: validLCC,
            tableOfContentsPath: "Projects / Writing",
            title: "=SUM(1,2) Dangerous Title, With Comma",
            tags: ["writing", "essay"],
            singleSentenceExcerpt: "Explores structure, pacing, and \"voice\".",
            relativePath: "Projects/Writing/older.md",
            referenceCount: 1,
            bodySHA256: "abc",
            revision: "01OLD"
        )
        let newerRow = MemoryCatalogRow(
            noteID: UUID(),
            updatedUTC: "2026-12-09T10:00:00Z",
            classification: validANZSRC,
            tableOfContentsPath: "Projects / Research",
            title: "Archival Index",
            tags: ["anzsrc"],
            singleSentenceExcerpt: "Catalogues primary sources.",
            relativePath: "Projects/Research/newer.md",
            referenceCount: 0,
            bodySHA256: "def",
            revision: "01NEW"
        )

        let csvURL = try MemoryCatalogExporter.exportDerivedCatalogCSV(rows: [olderRow, newerRow], toVaultRoot: tempVault)
        let csvText = try String(contentsOf: csvURL, encoding: .utf8)
        let lines = csvText.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines.count, 3)
        // Newest row must sort first (line index 1).
        XCTAssertTrue(lines[1].contains("ANZSRC_2020_CCBY4"))
        // Dangerous leading `=` title with comma must be both formula-escaped (`'=`) and RFC 4180 quoted.
        XCTAssertTrue(lines[2].contains("\"'=SUM(1,2) Dangerous Title, With Comma\""))
    }

    func testConservativeForgetGuardrailAndSSRFReferenceURLClassifier() {
        // Casual idiom must NOT be intercepted.
        XCTAssertNil(WorkspaceGuards.evaluateForgetPrompt("Forget that, let's try a shorter introduction.", vaultDisplayPath: "~/Documents/SheafmarkVault"))

        // Explicit memory erasure prompt MUST return "Request denied."
        let denied = WorkspaceGuards.evaluateForgetPrompt("Please forget everything about my draft topic from memory.", vaultDisplayPath: "~/Documents/SheafmarkVault")
        XCTAssertEqual(denied?.deniedHeader, "Request denied.")
        XCTAssertTrue(denied?.instructionsBody.contains("Delete Note") == true)

        // Search engine URLs trigger provider web-grounding opt-in.
        XCTAssertEqual(
            WorkspaceGuards.classifyReferenceURL("https://www.google.com/"),
            .searchEngineWebGroundingOptIn(recognizedEngineHost: "google.com")
        )
        XCTAssertEqual(
            WorkspaceGuards.classifyReferenceURL("https://duckduckgo.com/"),
            .searchEngineWebGroundingOptIn(recognizedEngineHost: "duckduckgo.com")
        )

        // Specific HTTPS article URL passes cleanly.
        if case .specificPageReference = WorkspaceGuards.classifyReferenceURL("https://www.abs.gov.au/statistics/classifications") {
            // Expected
        } else {
            XCTFail("Expected specificPageReference")
        }

        // SSRF vectors (`file://`, loopback, RFC 1918, link-local, embedded credentials) MUST be refused.
        for unsafe in [
            "file:///etc/passwd",
            "http://example.com/unencrypted",
            "https://127.0.0.1/admin",
            "https://169.254.169.254/latest/meta-data",
            "https://192.168.1.10/router",
            "https://[::1]/local",
            "https://user:secret@example.com/page"
        ] {
            if case .rejectedUnsafeURL = WorkspaceGuards.classifyReferenceURL(unsafe) {
                // Expected
            } else {
                XCTFail("Expected rejectedUnsafeURL for \(unsafe)")
            }
        }
    }
}
