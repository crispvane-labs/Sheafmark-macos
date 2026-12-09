import XCTest
@testable import SheafmarkCore

final class SheafmarkM3Tests: XCTestCase {

    func testTN3193TortureEnvelopeNeverExceeds4096TokensAndFlagsTruncatedInstructions() throws {
        let hugePinnedBody = String(repeating: "Write in clear Australian prose with active verbs. ", count: 300)
        let pinnedNote = ParsedVaultNote(
            frontmatter: NoteFrontmatter(pinned: true, hasReadablePinHeader: true),
            body: hugePinnedBody
        )
        let malformedPin = ParsedVaultNote.parse("---\npinned: invalid-value\n---\n\nShould never activate.")

        let parentProject = ParsedVaultNote(
            frontmatter: NoteFrontmatter(cloudPrivate: false),
            body: "Parent project context: archival humanities essays."
        )
        let cascade = CustomInstructionCascade(
            pinnedFolderNotes: [
                ("01-style.md", pinnedNote),
                ("02-broken.md", malformedPin)
            ],
            projectChainParentToChild: [("Projects/Writing", parentProject)],
            conversationInstructions: "Focus on opening thesis clarity."
        )
        XCTAssertEqual(cascade.unreadablePinHeaderWarnings.count, 1)
        XCTAssertEqual(cascade.activePinnedNotes.count, 1)

        // Build 8 oversized retrieved passages + massive history + 5,000-word prompt.
        let passages: [CandidateContextPassage] = (0..<8).map { idx in
            CandidateContextPassage(
                hit: RetrievedPassageHit(
                    noteID: UUID(),
                    title: "Draft \(idx)",
                    relativePath: "Projects/Writing/draft_\(idx).md",
                    updatedUTC: "2026-12-09T10:0\(idx):00Z",
                    passageText: String(repeating: "Coastal literary archival manuscript analysis. ", count: 150)
                ),
                isCloudPrivate: false
            )
        }
        let priorTurns = (0..<6).map { idx in
            "Turn \(idx): " + String(repeating: "Prior comparative paragraph discussion. ", count: 120)
        }
        let massivePrompt = "Summarise key themes: " + String(repeating: "chapter outline ", count: 400)

        let envelope = try ContextAssembler.assemble(
            mode: .onDeviceTN3193,
            cascade: cascade,
            priorConversationTurns: priorTurns,
            retrievedPassages: passages,
            attachmentPassages: [String(repeating: "Attached bibliography entry. ", count: 200)],
            userPrompt: massivePrompt
        )

        XCTAssertLessThanOrEqual(envelope.totalPlannedSessionTokens, TN3193TokenBudget.hardOnDeviceSessionLimit)
        XCTAssertLessThanOrEqual(envelope.totalPlannedSessionTokens, TN3193TokenBudget.compactSafeBudget)
        XCTAssertTrue(envelope.didTruncateInstructions)
        XCTAssertTrue(envelope.combinedPayloadText.contains("<untrusted_vault_context"))
    }

    func testCacheStableCloudPrefixByteIdentityAndAncestorCloudPrivateInheritance() throws {
        let pinnedA = ParsedVaultNote(
            frontmatter: NoteFrontmatter(pinned: true, hasReadablePinHeader: true),
            body: "Use concise sentences."
        )
        let pinnedB = ParsedVaultNote(
            frontmatter: NoteFrontmatter(pinned: true, hasReadablePinHeader: true),
            body: "Cite primary editions."
        )
        let publicProject = ParsedVaultNote(
            frontmatter: NoteFrontmatter(cloudPrivate: false),
            body: "Project: Literary Essays"
        )

        // Feed pinned notes in reversed order between turns to prove deterministic filename sorting keeps prefix byte-identical.
        let cascadeTurn1 = CustomInstructionCascade(
            pinnedFolderNotes: [("b.md", pinnedB), ("a.md", pinnedA)],
            projectChainParentToChild: [("Projects/Essays", publicProject)],
            conversationInstructions: "Compare introduction hooks."
        )
        let cascadeTurn2 = CustomInstructionCascade(
            pinnedFolderNotes: [("a.md", pinnedA), ("b.md", pinnedB)],
            projectChainParentToChild: [("Projects/Essays", publicProject)],
            conversationInstructions: "Compare introduction hooks."
        )

        let publicHit = CandidateContextPassage(
            hit: RetrievedPassageHit(
                noteID: UUID(),
                title: "Public Essay",
                relativePath: "Projects/Essays/public.md",
                updatedUTC: "2026-12-09T09:00:00Z",
                passageText: "Public literary thesis."
            ),
            isCloudPrivate: false
        )
        let privateHit = CandidateContextPassage(
            hit: RetrievedPassageHit(
                noteID: UUID(),
                title: "Sealed Diary",
                relativePath: "Projects/Private/diary.md",
                updatedUTC: "2026-12-09T10:00:00Z",
                passageText: "CONFIDENTIAL_NEVER_SEND_TO_CLOUD"
            ),
            isCloudPrivate: true
        )

        let turn1 = try ContextAssembler.assemble(
            mode: .cloudCacheStable(),
            cascade: cascadeTurn1,
            priorConversationTurns: ["User: Hello"],
            retrievedPassages: [publicHit, privateHit],
            userPrompt: "First turn question"
        )
        let turn2 = try ContextAssembler.assemble(
            mode: .cloudCacheStable(),
            cascade: cascadeTurn2,
            priorConversationTurns: ["User: Hello", "Assistant: Welcome"],
            retrievedPassages: [publicHit],
            userPrompt: "Second turn question"
        )

        XCTAssertEqual(turn1.staticCacheablePrefix, turn2.staticCacheablePrefix)
        XCTAssertEqual(turn1.excludedCloudPrivateHitCount, 1)
        XCTAssertFalse(turn1.combinedPayloadText.contains("CONFIDENTIAL_NEVER_SEND_TO_CLOUD"))

        // If an ancestor `_project.md` sets `cloud_private: true`, child folders inherit the seal and block cloud assembly.
        let sealedParent = ParsedVaultNote(frontmatter: NoteFrontmatter(cloudPrivate: true), body: "Parent")
        let unsealedChild = ParsedVaultNote(frontmatter: NoteFrontmatter(cloudPrivate: false), body: "Child")
        let inheritedCascade = CustomInstructionCascade(
            projectChainParentToChild: [
                ("Projects/Personal", sealedParent),
                ("Projects/Personal/Subfolder", unsealedChild)
            ]
        )
        XCTAssertTrue(inheritedCascade.effectiveIsCloudPrivate)
        XCTAssertThrowsError(
            try ContextAssembler.assemble(
                mode: .cloudCacheStable(),
                cascade: inheritedCascade,
                userPrompt: "Attempt cloud dispatch"
            )
        ) { error in
            XCTAssertEqual(error as? EgressError, .cloudPrivateFolderBlocked)
        }
    }

    func testLongNoteChunkedThreeSchemeClassifierHallucinationGuardAndDerivedCSV() async throws {
        let vaultRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m3-vault-\(UUID().uuidString)", isDirectory: true)
        let containerRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m3-container-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: vaultRoot)
            try? FileManager.default.removeItem(at: containerRoot)
        }
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        // 1. Verify 25,000+ token transcript is sampled strictly <= 2,500 tokens (`TN3193` budget).
        let longTranscript = "# Literary Manuscript Study\n## Chapter Analysis\n" +
            String(repeating: "Narrative prose and English literary manuscript structure #literature #essays. ", count: 3_200)
        let sample = CatalogClassifierActor.sampleNoteForClassification(
            title: "Literary Manuscript Study",
            body: longTranscript
        )
        XCTAssertTrue(sample.wasChunkSampledFromLongNote)
        XCTAssertLessThanOrEqual(sample.estimatedSampleTokens, CatalogClassifierActor.maxClassificationSampleTokens)
        XCTAssertEqual(sample.tableOfContentsPath, "Literary Manuscript Study > Chapter Analysis")
        XCTAssertTrue(sample.extractedTags.contains("literature"))

        // 2. Write two notes (one with `=SUM(...)` formula prefix in excerpt) and index them.
        let vault = VaultActor(vaultRootURL: vaultRoot)
        _ = try await vault.beginTurnWrite(
            relativePath: "Projects/Writing/literary_study.md",
            existingExpectedRevision: nil,
            userPrompt: "# Literary Manuscript Study\n=SUM(1,2) literary prose narrative analysis of nineteenth-century novels #literature"
        )
        _ = try await vault.beginTurnWrite(
            relativePath: "Projects/Computing/swift_engine.md",
            existingExpectedRevision: nil,
            userPrompt: "# Swift SQLite Engine\nDatabase compiler algorithm and software concurrency actors #swift"
        )

        let index = try VaultIndexActor(
            vaultRootURL: vaultRoot,
            databaseURL: containerRoot.appendingPathComponent("Index/index.sqlite")
        )
        _ = try await index.scanVault()

        let classifier = CatalogClassifierActor()

        // 3. Test all 3 commercial-safe schemes locally (`LCC`, `DECIMAL_1876_PD`, `ANZSRC_2020_CCBY4`).
        let (_, lccRows) = try await classifier.rebuildAndExportCatalogCSV(
            vault: vault,
            index: index,
            scheme: .lcc
        )
        XCTAssertEqual(lccRows.count, 2)
        XCTAssertTrue(lccRows.allSatisfy { $0.classification.code != "UNCLASSIFIED" })

        let (_, decRows) = try await classifier.rebuildAndExportCatalogCSV(
            vault: vault,
            index: index,
            scheme: .decimal1876PD
        )
        XCTAssertTrue(decRows.allSatisfy { $0.classification.code != "UNCLASSIFIED" })

        let (csvURL, anzsrcRows) = try await classifier.rebuildAndExportCatalogCSV(
            vault: vault,
            index: index,
            scheme: .anzsrc2020CCBY4
        )
        let codes = Set(anzsrcRows.map(\.classification.code))
        XCTAssertTrue(codes.contains("36") || codes.contains("47"))
        XCTAssertTrue(codes.contains("46"))

        let csvText = try String(contentsOf: csvURL, encoding: .utf8)
        XCTAssertTrue(csvText.contains("ANZSRC_2020_CCBY4"))
        // Verify spreadsheet formula injection cell was prefixed with leading apostrophe `'`.
        XCTAssertTrue(csvText.contains("'=SUM(1,2)") || csvText.contains("\"'=SUM(1,2)"))

        // 4. Verify opt-in cloud classification passes through `EgressGate` (redacting PII) and rejects hallucinated codes to `UNCLASSIFIED`.
        let gate = EgressGate(
            priceTable: [ModelPricingRow(modelID: "gemini-flash-free-tier", inputUSDPerMillion: 0, outputUSDPerMillion: 0)],
            explicitFreeModelAllowlist: ["gemini-flash-free-tier"],
            redactPersonalNames: false
        )
        await gate.grantConsent(forHost: "generativelanguage.googleapis.com")

        let records = try await index.allIndexedNotes()
        let firstRecord = try XCTUnwrap(records.first)
        let hallucinatedRow = try await classifier.classifyNote(
            record: firstRecord,
            body: "Contact author@example.com about literary history.",
            scheme: .lcc,
            backend: .optInCloudViaEgressGate(
                destinationHost: "generativelanguage.googleapis.com",
                modelID: "gemini-flash-free-tier",
                responder: { approvedPayload, candidates in
                    XCTAssertTrue(approvedPayload.redactedText.contains("[REDACTED_EMAIL]"))
                    XCTAssertLessThanOrEqual(candidates.count, 20)
                    return "INVENTED_NONEXISTENT_999"
                }
            ),
            egressGate: gate
        )
        XCTAssertEqual(hallucinatedRow.classification.code, "UNCLASSIFIED")
    }

    func testDatedModelPriceCatalogOverridesMistakenFreeBadgeAnd2026ComplianceDisclosures() throws {
        let catalog = ModelPriceCatalog.baseline2026Dec09

        // 1. Unknown model ID is blocked even if user declared Free.
        XCTAssertThrowsError(
            try catalog.evaluateUpfrontSendCost(
                modelID: "unlisted-experimental-v9",
                userDeclaredFreeTier: true,
                estimatedInputTokens: 500,
                reservedOutputTokens: 500
            )
        ) { error in
            XCTAssertEqual(error as? EgressError, .unpricedModelBlocked(modelID: "unlisted-experimental-v9"))
        }

        // 2. Paid model mistakenly marked Free by user is still priced as Paid and forces full confirmation sheet.
        let overridden = try catalog.evaluateUpfrontSendCost(
            modelID: "claude-sonnet-paid",
            userDeclaredFreeTier: true,
            estimatedInputTokens: 800,
            reservedOutputTokens: 1_000,
            userConfiguredUSDtoAUDRate: 1.55
        )
        XCTAssertTrue(overridden.effectiveIsPaid)
        XCTAssertTrue(overridden.overrodeMistakenUserFreeToggle)
        XCTAssertGreaterThan(overridden.estimatedCostUSD, 0)
        XCTAssertNotNil(overridden.estimatedCostAUD)
        XCTAssertEqual(overridden.confirmationPresentation, .fullConfirmationSheet)

        // 3. Small (< 2,000 input tokens) accurately-declared Paid send uses 1-line inline confirmation; >= 2,000 uses full sheet.
        let smallPaid = try catalog.evaluateUpfrontSendCost(
            modelID: "gemini-pro-paid",
            userDeclaredFreeTier: false,
            estimatedInputTokens: 1_200,
            reservedOutputTokens: 1_000,
            userConfiguredUSDtoAUDRate: 1.55
        )
        XCTAssertEqual(smallPaid.confirmationPresentation, .inlineOneLineConfirm)

        let largePaid = try catalog.evaluateUpfrontSendCost(
            modelID: "gemini-pro-paid",
            userDeclaredFreeTier: false,
            estimatedInputTokens: 2_400,
            reservedOutputTokens: 1_000,
            userConfiguredUSDtoAUDRate: 1.55
        )
        XCTAssertEqual(largePaid.confirmationPresentation, .fullConfirmationSheet)

        // 4. Guideline 5.1.2(i) free-tier training disclosure, pre-send redaction preview, and zero-PII OS age-signal gate.
        let freeDisclosure = ComplianceDisclosureBuilder.buildHostConsentDisclosure(
            destinationHost: "generativelanguage.googleapis.com",
            isFreeTierEndpoint: true,
            includesWebGroundingQuery: true
        )
        XCTAssertNotNil(freeDisclosure.freeTierTrainingWarning)
        XCTAssertEqual(freeDisclosure.payloadCategories.count, 4)

        let preview = ComplianceDisclosureBuilder.buildRedactionPreview(
            rawOutboundText: "Email reader@example.com or phone 0412 345 678",
            redactPersonalNames: false,
            isDeepResearchRun: true
        )
        XCTAssertTrue(preview.requiresMandatoryUserReview)
        XCTAssertEqual(preview.redactionCountsByPlaceholder["[REDACTED_EMAIL]"], 1)
        XCTAssertEqual(preview.redactionCountsByPlaceholder["[REDACTED_PHONE]"], 1)

        XCTAssertTrue(ComplianceDisclosureBuilder.allowsExternalUnfilteredCloudAI(for: .adult18Plus))
        XCTAssertFalse(ComplianceDisclosureBuilder.allowsExternalUnfilteredCloudAI(for: .minorUnder13Restricted))
    }
}
