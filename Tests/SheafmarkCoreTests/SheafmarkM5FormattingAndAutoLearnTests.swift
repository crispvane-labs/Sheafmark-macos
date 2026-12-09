import XCTest
@testable import SheafmarkCore

final class SheafmarkM5FormattingAndAutoLearnTests: XCTestCase {

    func testAllFourHelpDocumentsRenderWithZeroRawMarkdownFormattingTokens() throws {
        let testFileURL = URL(fileURLWithPath: "\(#filePath)")
        let repoRootURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let resourcesDir = repoRootURL.appendingPathComponent("Sources/SheafmarkApp/Resources", isDirectory: true)
        let reportConcernMarkdown = """
        # Report a Concern

        - **Safety, AI Output, or Accessibility Issues:** Open an issue or advisory via the project's official repository support channel listed on the App Store product page.
        - **Security Vulnerabilities:** Do not post security exploits publicly. Submit a private report via GitHub Private Vulnerability Reporting (`Security > Advisories > Report a vulnerability`) per `SECURITY.md` (24-hour critical acknowledgement / 72-hour standard acknowledgement).
        """

        let documents: [(name: String, markdown: String)] = [
            ("HelpHowToUse.md", try String(contentsOf: resourcesDir.appendingPathComponent("HelpHowToUse.md"), encoding: .utf8)),
            ("PrivacyPolicy.md", try String(contentsOf: resourcesDir.appendingPathComponent("PrivacyPolicy.md"), encoding: .utf8)),
            ("ThirdPartyNotices.md", try String(contentsOf: resourcesDir.appendingPathComponent("ThirdPartyNotices.md"), encoding: .utf8)),
            ("Report a Concern", reportConcernMarkdown)
        ]

        for doc in documents {
            let blocks = MarkdownDocumentParser.parseBlocks(doc.markdown)
            XCTAssertFalse(blocks.isEmpty, "\(doc.name) should parse into non-empty formatted blocks.")

            let visibleText = MarkdownDocumentParser.renderVisiblePlainText(doc.markdown)
            XCTAssertFalse(visibleText.contains("**"), "\(doc.name) leaked raw '**' bold markers:\n\(visibleText)")
            XCTAssertFalse(visibleText.contains("***"), "\(doc.name) leaked raw '***' emphasis markers:\n\(visibleText)")
            XCTAssertFalse(visibleText.contains("`"), "\(doc.name) leaked raw backtick code markers:\n\(visibleText)")

            for line in visibleText.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                XCTAssertFalse(trimmed.hasPrefix("# "), "\(doc.name) leaked raw H1 marker: \(trimmed)")
                XCTAssertFalse(trimmed.hasPrefix("## "), "\(doc.name) leaked raw H2 marker: \(trimmed)")
                XCTAssertFalse(trimmed.hasPrefix("### "), "\(doc.name) leaked raw H3 marker: \(trimmed)")
                XCTAssertNotEqual(trimmed, "---", "\(doc.name) leaked raw horizontal rule marker.")
                XCTAssertFalse(trimmed.hasPrefix("- "), "\(doc.name) leaked raw dash bullet marker: \(trimmed)")
            }
        }

        // Verify bold, italic, and code presentation intents are genuinely applied rather than merely stripped.
        let sampleInline = MarkdownDocumentParser.renderInlineAttributedString(
            "Welcome to **Sheafmark** (`Cmd+N`) and ***\"Request denied\"***."
        )
        let plain = String(sampleInline.characters)
        XCTAssertEqual(plain, "Welcome to Sheafmark (Cmd+N) and \"Request denied\".")

        var foundBold = false
        var foundCode = false
        var foundItalic = false
        for run in sampleInline.runs {
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.stronglyEmphasized) { foundBold = true }
                if intent.contains(.code) { foundCode = true }
                if intent.contains(.emphasized) { foundItalic = true }
            }
        }
        XCTAssertTrue(foundBold, "Expected bold presentation intent.")
        XCTAssertTrue(foundCode, "Expected inline code presentation intent.")
        XCTAssertTrue(foundItalic, "Expected italic presentation intent.")
    }

    func testFinderFolderMonitorDetectsNewMarkdownFileAndAutoLearnsIntoMemoriesCatalog() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-autolearn-\(UUID().uuidString)", isDirectory: true)
        let vaultDir = tempRoot.appendingPathComponent("Vault", isDirectory: true)
        let inboxDir = vaultDir.appendingPathComponent("Inbox", isDirectory: true)
        let dbURL = tempRoot.appendingPathComponent("ContainerIndex/index.sqlite", isDirectory: false)
        try FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let vault = VaultActor(vaultRootURL: vaultDir)
        let index = try VaultIndexActor(vaultRootURL: vaultDir, databaseURL: dbURL)
        let classifier = CatalogClassifierActor()

        let changeDetected = XCTestExpectation(description: "VaultFolderMonitor detects newly dropped Markdown file in Finder folder")
        let monitor = VaultFolderMonitor(rootURL: vaultDir, debounceInterval: 0.1) {
            changeDetected.fulfill()
        }
        monitor.start()
        defer { monitor.stop() }

        // Drop a brand-new plain Markdown file (with zero frontmatter) directly into the Finder Vault folder.
        let droppedFileURL = inboxDir.appendingPathComponent("quantum_optics_notes.md", isDirectory: false)
        let rawMarkdown = """
        # Quantum Optics Seminar Notes

        Discussed coherent photon states, interferometry, and Swift numerical simulation benchmarks.
        """
        try Data(rawMarkdown.utf8).write(to: droppedFileURL, options: .atomic)

        // Also drop a canonical user Markdown memory note inside `AI memories/`.
        let memoriesDir = vaultDir.appendingPathComponent("AI memories", isDirectory: true)
        try FileManager.default.createDirectory(at: memoriesDir, withIntermediateDirectories: true)
        let userMemoryURL = memoriesDir.appendingPathComponent("writing_style_memory.md", isDirectory: false)
        let userMemoryMarkdown = """
        # Writing Style Memory

        Prefer clear, concise, respectful, and neutral prose with active verbs.
        """
        try Data(userMemoryMarkdown.utf8).write(to: userMemoryURL, options: .atomic)

        await fulfillment(of: [changeDetected], timeout: 3.0)

        // Rescan & auto-learn into FTS5 index and disposable Markdown overview (`AI memories/ai_memories_index.md`).
        let scanReport = try await index.scanVault()
        XCTAssertEqual(scanReport.indexedOrUpdatedCount, 2)

        let query = SearchOperatorParser.parseSearchField("interferometry")
        let hits = try await index.search(query: query)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.title, "Quantum Optics Seminar Notes")

        let (mdIndexURL, rows) = try await classifier.rebuildAndExportMarkdownIndex(
            vault: vault,
            index: index,
            scheme: .lcc
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: mdIndexURL.path))
        XCTAssertEqual(mdIndexURL.lastPathComponent, "ai_memories_index.md")
        XCTAssertEqual(rows.count, 2)

        let renderedOverview = try String(contentsOf: mdIndexURL, encoding: .utf8)
        XCTAssertTrue(renderedOverview.contains("# AI Memories Overview"))
        XCTAssertTrue(renderedOverview.contains("Quantum Optics Seminar Notes"))
        XCTAssertTrue(renderedOverview.contains("Writing Style Memory"))

        // Re-scanning after writing `ai_memories_index.md` must skip the generated overview file (zero self-indexing loops).
        let followUpScan = try await index.scanVault()
        XCTAssertEqual(followUpScan.indexedOrUpdatedCount, 0)
        XCTAssertEqual(followUpScan.removedStaleCount, 0)

        // Optional disposable CSV export remains available on demand.
        let (csvURL, csvRows) = try await classifier.rebuildAndExportCatalogCSV(
            vault: vault,
            index: index,
            scheme: .lcc
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: csvURL.path))
        XCTAssertEqual(csvRows.count, 2)
    }

    func testThreeWorkspaceSpacesCanIndependentlyFoldAndExpandWithMinimumOnePaneGuard() {
        var state = WorkspacePaneVisibilityState()
        XCTAssertEqual(state.visibleCount, 3)
        XCTAssertTrue(state.canFold(.notesList))
        XCTAssertTrue(state.canFold(.conversation))
        XCTAssertTrue(state.canFold(.inspector))

        // Fold Space 1 (Notes & Search) and Space 3 (Inspector), leaving Space 2 (Conversation) open.
        XCTAssertTrue(state.toggle(.notesList))
        XCTAssertFalse(state.isNotesListVisible)
        XCTAssertEqual(state.visibleCount, 2)

        XCTAssertTrue(state.toggle(.inspector))
        XCTAssertFalse(state.isInspectorVisible)
        XCTAssertEqual(state.visibleCount, 1)

        // Attempting to fold the final remaining space must be refused so the window never goes blank.
        XCTAssertFalse(state.canFold(.conversation))
        XCTAssertFalse(state.toggle(.conversation))
        XCTAssertTrue(state.isConversationVisible)

        // Expanding Space 1 allows folding Space 2 (Conversation) so any combination works.
        state.ensureVisible(.notesList)
        XCTAssertTrue(state.isNotesListVisible)
        XCTAssertTrue(state.toggle(.conversation))
        XCTAssertFalse(state.isConversationVisible)
        XCTAssertEqual(state.visibleCount, 1)

        // Expand All restores all three spaces cleanly.
        state.expandAll()
        XCTAssertEqual(state.visibleCount, 3)
        XCTAssertTrue(state.isNotesListVisible && state.isConversationVisible && state.isInspectorVisible)
    }

    func testEndpointResolverAndOfflineCrisisDetectionHelpers() async {
        // Local on-device model resolves to nil (never opens an external HTTPS socket).
        XCTAssertNil(
            ProviderTransportActor.resolveEndpointDescriptor(
                modelID: ModelDropdownPreferences.defaultLocalModelID,
                matchingProfile: nil
            )
        )

        // Built-in cloud models resolve to their canonical public HTTPS endpoints.
        let gemini = ProviderTransportActor.resolveEndpointDescriptor(
            modelID: "gemini-flash-free-tier",
            matchingProfile: nil
        )
        XCTAssertEqual(gemini?.endpointURL.host, "generativelanguage.googleapis.com")
        XCTAssertEqual(gemini?.wireFormat, .geminiGenerateContent)

        let claude = ProviderTransportActor.resolveEndpointDescriptor(
            modelID: "claude-sonnet-paid",
            matchingProfile: nil
        )
        XCTAssertEqual(claude?.endpointURL.host, "api.anthropic.com")
        XCTAssertEqual(claude?.wireFormat, .anthropicMessages)

        // Offline crisis indicator check triggers locally without network I/O.
        XCTAssertNotNil(EgressGate.detectOfflineCrisisNotice(in: "I feel like I want to die tonight"))
        XCTAssertNil(EgressGate.detectOfflineCrisisNotice(in: "Summarise my library notes."))

        // EgressGate consent listing and monthly ceiling update work cleanly.
        let gate = EgressGate(monthlyCeilingAUD: 20.0)
        await gate.grantConsent(forHost: "api.anthropic.com")
        await gate.updateMonthlyCeilingAUD(50.0)
        let hosts = await gate.allConsentedHosts()
        XCTAssertEqual(hosts, ["api.anthropic.com"])
    }

    func testWorkspaceSettingsStoreRoundTripsPreferencesAndVaultBookmarkWithoutSecrets() throws {
        let suiteName = "au.com.sheafmark.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Expected isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = WorkspaceSettingsStore(userDefaults: defaults)
        let metadataRow = APIKeyProfileRow(
            id: UUID(),
            nickname: "Work Gemini",
            provider: .gemini,
            userDeclaredFreeTier: false,
            maskedKeySuffix: "••••9876",
            verifiedModelIDs: ["gemini-pro-paid"],
            createdUTC: "2026-12-10T00:00:00Z"
        )
        let prefs = WorkspacePersistedPreferences(
            modelPreferences: ModelDropdownPreferences(
                orderedModelIDs: ["gemini-flash-free-tier", "apple-foundation-on-device"]
            ),
            apiKeyMetadataRows: [metadataRow],
            consentedHosts: ["generativelanguage.googleapis.com"],
            monthlyAUDCeiling: 45.0,
            activeClassificationScheme: .anzsrc2020CCBY4,
            isNotesListVisible: false,
            isConversationVisible: true,
            isInspectorVisible: true
        )
        store.savePreferences(prefs)

        let loaded = store.loadPreferences()
        XCTAssertEqual(loaded, prefs)
        XCTAssertEqual(loaded.paneVisibilityState.isNotesListVisible, false)
        XCTAssertEqual(loaded.paneVisibilityState.isConversationVisible, true)
        XCTAssertEqual(loaded.paneVisibilityState.isInspectorVisible, true)

        // Confirm raw JSON persisted in UserDefaults contains masked suffix only and zero secret key fields.
        let rawData = defaults.data(forKey: WorkspaceSettingsStore.preferencesDefaultsKey)
        let rawJSON = rawData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertTrue(rawJSON.contains("Work Gemini"))
        XCTAssertFalse(rawJSON.contains("rawSecretKey"))

        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-bookmark-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempVault, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempVault) }

        store.saveVaultFolderBookmark(for: tempVault)
        let resolved = store.resolveVaultFolderBookmark()
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.url.standardizedFileURL.path, tempVault.standardizedFileURL.path)
    }

    func testVaultInstructionPersistenceSavesPinnedProjectChatAndInheritsCloudPrivate() async throws {
        let tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-instructions-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempVault, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempVault) }

        let vault = VaultActor(vaultRootURL: tempVault)

        // 1. Save Pinned instructions.
        let pinnedPath = try await VaultInstructionPersistence.saveScopedInstruction(
            vault: vault,
            scope: .pinned,
            folderPath: "Projects/Confidential/Subfolder",
            selectedNoteRelativePath: nil,
            instructionText: "Always reply in concise bullet points.",
            isCloudPrivateFolder: false
        )
        XCTAssertEqual(pinnedPath, "Custom Instructions/pinned_instructions.md")

        // 2. Seal parent folder as Cloud-Private and save child project instructions.
        let parentProjectPath = try await VaultInstructionPersistence.saveFolderCloudPrivate(
            vault: vault,
            folderPath: "Projects/Confidential",
            isCloudPrivate: true,
            fallbackProjectInstructionText: "Keep confidential client notes strictly offline."
        )
        XCTAssertEqual(parentProjectPath, "Projects/Confidential/_project.md")

        let childProjectPath = try await VaultInstructionPersistence.saveScopedInstruction(
            vault: vault,
            scope: .project,
            folderPath: "Projects/Confidential/Subfolder",
            selectedNoteRelativePath: nil,
            instructionText: "Focus on drafting the architecture summary.",
            isCloudPrivateFolder: false
        )
        XCTAssertEqual(childProjectPath, "Projects/Confidential/Subfolder/_project.md")

        // 3. Save Chat instructions tied to a specific note.
        let chatPath = try await VaultInstructionPersistence.saveScopedInstruction(
            vault: vault,
            scope: .chat,
            folderPath: "Projects/Confidential/Subfolder",
            selectedNoteRelativePath: "Projects/Confidential/Subfolder/notes.md",
            instructionText: "Compare pros and cons briefly.",
            isCloudPrivateFolder: false
        )
        XCTAssertEqual(chatPath, "Projects/Confidential/Subfolder/notes_instructions.md")

        // 4. Child folder inherits Cloud-Private from parent `_project.md`.
        let childState = await VaultInstructionPersistence.loadScopedState(
            vault: vault,
            scope: .project,
            folderPath: "Projects/Confidential/Subfolder",
            selectedNoteRelativePath: "Projects/Confidential/Subfolder/notes.md"
        )
        XCTAssertTrue(childState.hasSavedFile)
        XCTAssertEqual(childState.instructionText, "Focus on drafting the architecture summary.")
        XCTAssertTrue(childState.isFolderCloudPrivate)
        XCTAssertTrue(childState.inheritedCloudPrivateFromParent)

        // 5. Live cascade reads all three persisted layers from disk and enforces Cloud-Private inheritance.
        let cascade = await VaultInstructionPersistence.buildLiveCascade(
            vault: vault,
            folderPath: "Projects/Confidential/Subfolder",
            selectedNoteRelativePath: "Projects/Confidential/Subfolder/notes.md"
        )
        XCTAssertEqual(cascade.activePinnedNotes.count, 1)
        XCTAssertEqual(cascade.projectInstructionsParentToChild.count, 2)
        XCTAssertEqual(cascade.conversationInstructions, "Compare pros and cons briefly.")
        XCTAssertTrue(cascade.effectiveIsCloudPrivate)

        // Cloud context assembly must still reject a Cloud-Private cascade.
        XCTAssertThrowsError(try ContextAssembler.assemble(
            mode: .cloudCacheStable(),
            cascade: cascade,
            retrievedPassages: [],
            userPrompt: "Test prompt"
        ))
    }
}
