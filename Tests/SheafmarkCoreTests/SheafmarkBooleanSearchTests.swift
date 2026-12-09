import XCTest
@testable import SheafmarkCore

final class SheafmarkBooleanSearchTests: XCTestCase {

    func testFourRulePlainTextTagExtractorAndLegacyYAMLSupport() {
        let rawNote = """
        ---
        schema: 1
        id: 11111111-1111-1111-1111-111111111111
        revision: 01REV
        created: 2026-12-09T10:00:00Z
        updated: 2026-12-10T08:00:00Z
        pinned: false
        cloud_private: false
        tags: [Koha, "library/cataloguing"]
        ---

        # ATX Heading Must Never Be A Tag
        ### Subheading Also Ignored

        Reviewing C# bindings and https://example.org/docs/page#section-2 for issue #42 and #1.
        Real tags: #Book-Notes, #book_notes, #library/koha, #圖書館.

        ```bash
        #!/bin/zsh
        #not-a-tag-inside-code-fence
        ```
        """

        let tags = MarkdownTagExtractor.extractTags(fromRawMarkdown: rawNote)
        XCTAssertEqual(tags, ["koha", "library/cataloguing", "book-notes", "book_notes", "library/koha", "圖書館"])
        XCTAssertFalse(tags.contains("section-2"))
        XCTAssertFalse(tags.contains("42"))
        XCTAssertFalse(tags.contains("1"))
        XCTAssertFalse(tags.contains("atx"))
        XCTAssertFalse(tags.contains("not-a-tag-inside-code-fence"))
    }

    func testCoreBooleanPrecedenceTagUntaggedAndScopedSearchAcrossConversations() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-boolsearch-\(UUID().uuidString)", isDirectory: true)
        let vaultDir = tempRoot.appendingPathComponent("Vault", isDirectory: true)
        let dbURL = tempRoot.appendingPathComponent("Index/index.sqlite", isDirectory: false)
        try FileManager.default.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let vault = VaultActor(vaultRootURL: vaultDir)
        let index = try VaultIndexActor(vaultRootURL: vaultDir, databaseURL: dbURL)

        // 1. Tagged conversation about Koha library cataloguing (nested tag + hyphenated tag).
        let taggedKoha = ParsedVaultNote(
            frontmatter: NoteFrontmatter(
                updatedUTC: "2026-12-10T08:00:00Z",
                pinned: true,
                cloudPrivate: false
            ),
            body: """
            # Koha Z39.50 Cataloguing Notes
            ## MARC 21 Record Workflow
            Discussed "marc 21 record" import and librarian batch updates.
            #library/koha #swinburne #active-work
            """
        )
        try await vault.writeCompleteNote(relativePath: "Projects/Library/koha_notes.md", note: taggedKoha)

        // 2. Tagged archived conversation about Alma (excluded by `-tag:archive`).
        let taggedArchive = ParsedVaultNote(
            frontmatter: NoteFrontmatter(
                updatedUTC: "2026-12-02T09:00:00Z",
                pinned: false,
                cloudPrivate: true
            ),
            body: """
            # Alma Migration Retrospective
            Archived notes on Alma vs Folio evaluation.
            #library/alma #archive
            """
        )
        try await vault.writeCompleteNote(relativePath: "Projects/Library/alma_archive.md", note: taggedArchive)

        // 3. Untagged conversation (zero tags — ideal for inbox triage).
        let untaggedInbox = ParsedVaultNote(
            frontmatter: NoteFrontmatter(
                updatedUTC: "2026-12-09T14:00:00Z",
                pinned: false,
                cloudPrivate: false
            ),
            body: """
            # Quick Inbox Conversation
            Comparing Folio and Koha cataloguing drafts without any hashtags yet.
            Check https://example.com/guide#overview and issue #99.
            """
        )
        try await vault.writeCompleteNote(relativePath: "Inbox/untagged_chat.md", note: untaggedInbox)

        let report = try await index.scanVault()
        XCTAssertEqual(report.indexedOrUpdatedCount, 3)

        // A. Conversations WITH tags (`has:tag` and `is:tagged`)
        let withTags = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("has:tag"))
        XCTAssertEqual(Set(withTags.map(\.noteID)), [taggedKoha.frontmatter.id, taggedArchive.frontmatter.id])

        let withTagsAlias = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("is:tagged"))
        XCTAssertEqual(Set(withTagsAlias.map(\.noteID)), [taggedKoha.frontmatter.id, taggedArchive.frontmatter.id])

        // B. Conversations WITHOUT tags (`-has:tag` and `is:untagged`)
        let withoutTags = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("-has:tag"))
        XCTAssertEqual(withoutTags.map(\.noteID), [untaggedInbox.frontmatter.id])

        let untaggedAlias = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("is:untagged"))
        XCTAssertEqual(untaggedAlias.map(\.noteID), [untaggedInbox.frontmatter.id])

        // C. Specific tag, wildcard nested tag (`tag:library*`), and tag exclusion (`has:tag -tag:archive`)
        let nestedLibrary = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("tag:library*"))
        XCTAssertEqual(Set(nestedLibrary.map(\.noteID)), [taggedKoha.frontmatter.id, taggedArchive.frontmatter.id])

        let activeTagged = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("has:tag -tag:archive"))
        XCTAssertEqual(activeTagged.map(\.noteID), [taggedKoha.frontmatter.id])

        let shorthandTag = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("#Swinburne"))
        XCTAssertEqual(shorthandTag.map(\.noteID), [taggedKoha.frontmatter.id])

        // D. Parenthesized OR + negated group `-(archive OR draft)` + exact phrase + prefix wildcard
        let groupedBool = try await index.searchNotes(
            query: SearchOperatorParser.parseSearchField("(koha OR alma) -(archive OR drafts)")
        )
        XCTAssertEqual(groupedBool.map(\.noteID), [taggedKoha.frontmatter.id])

        let pipeOr = try await index.searchNotes(
            query: SearchOperatorParser.parseSearchField("alma|\"marc 21 record\"")
        )
        XCTAssertEqual(Set(pipeOr.map(\.noteID)), [taggedKoha.frontmatter.id, taggedArchive.frontmatter.id])

        let prefixStem = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("librar* -is:private"))
        XCTAssertEqual(prefixStem.map(\.noteID), [taggedKoha.frontmatter.id])

        // E. Scoped headers (`inheader:` / `intitle:`), filename (`filename:`), dates (`after:`/`before:`), `is:pinned`, `is:private`
        let inHeader = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("inheader:\"MARC 21\""))
        XCTAssertEqual(inHeader.map(\.noteID), [taggedKoha.frontmatter.id])

        let byFilename = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("filename:untagged_chat"))
        XCTAssertEqual(byFilename.map(\.noteID), [untaggedInbox.frontmatter.id])

        let byDateRange = try await index.searchNotes(
            query: SearchOperatorParser.parseSearchField("after:2026-12-08 before:2026-12-09")
        )
        XCTAssertEqual(byDateRange.map(\.noteID), [untaggedInbox.frontmatter.id])

        let pinnedOnly = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("is:pinned"))
        XCTAssertEqual(pinnedOnly.map(\.noteID), [taggedKoha.frontmatter.id])

        let privateOnly = try await index.searchNotes(query: SearchOperatorParser.parseSearchField("is:private"))
        XCTAssertEqual(privateOnly.map(\.noteID), [taggedArchive.frontmatter.id])

        // F. Passage search (`index.search`) also returns hits for tag-only / untagged queries.
        let untaggedHits = try await index.search(query: SearchOperatorParser.parseSearchField("is:untagged"))
        XCTAssertEqual(untaggedHits.map(\.noteID), [untaggedInbox.frontmatter.id])
    }

    func testSearchOperatorHelpCatalogRendersZeroRawMarkdownTokensAndPassesKeyFreeCheck() {
        let md = SearchOperatorHelpCatalog.formattedReferenceMarkdown()
        let visible = MarkdownDocumentParser.renderVisiblePlainText(md)
        XCTAssertFalse(visible.contains("**"))
        XCTAssertFalse(visible.contains("`"))
        XCTAssertTrue(visible.contains("has:tag"))
        XCTAssertTrue(visible.contains("is:untagged"))
        XCTAssertEqual(ReleaseBundleComplianceValidator.validateKeyFreeHelpGuide(markdownText: md), [])
    }
}
