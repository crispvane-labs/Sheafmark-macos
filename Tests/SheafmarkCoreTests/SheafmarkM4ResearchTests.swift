import XCTest
@testable import SheafmarkCore

private actor BatchCallTracker {
    var callNumber = 0
    var failOnSecondCallWith429: Bool
    var seenPayloads: [String] = []

    init(failOnSecondCallWith429: Bool) {
        self.failOnSecondCallWith429 = failOnSecondCallWith429
    }

    func nextResponse(payload: String, webEnabled: Bool) -> CloudBatchStepOutput {
        callNumber += 1
        seenPayloads.append(payload)
        if failOnSecondCallWith429 && callNumber == 2 {
            return CloudBatchStepOutput(statusCode: 429, summaryText: "")
        }
        let sources = webEnabled ? ["Australian Literary Archive (https://www.nla.gov.au)"] : []
        return CloudBatchStepOutput(
            statusCode: 200,
            summaryText: "Synthesised batch finding #\(callNumber) covering primary literary manuscripts.",
            groundingSources: sources
        )
    }

    func disableFailureForResume() {
        failOnSecondCallWith429 = false
    }

    func totalCalls() -> Int {
        callNumber
    }

    func payloads() -> [String] {
        seenPayloads
    }
}

final class SheafmarkM4ResearchTests: XCTestCase {

    func testContainerCheckpointIsolationCloudStubGateMandatoryRedactionGateAndOnDeviceTN3193Bounds() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m4c-gates-\(UUID().uuidString)", isDirectory: true)
        let vaultRoot = tempDir.appendingPathComponent("Vault", isDirectory: true)
        let containerRoot = tempDir.appendingPathComponent("Container", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        // 1. Placing checkpoint directory inside the cloud-synced Vault must be forbidden.
        XCTAssertThrowsError(
            try DeepResearchActor(
                vaultRootURL: vaultRoot,
                checkpointDirectoryURL: vaultRoot.appendingPathComponent("BadCheckpoints")
            )
        ) { err in
            XCTAssertEqual(err as? DeepResearchError, .checkpointDirectoryInsideVaultForbidden)
        }

        let vault = VaultActor(vaultRootURL: vaultRoot)
        let index = try VaultIndexActor(
            vaultRootURL: vaultRoot,
            databaseURL: containerRoot.appendingPathComponent("Index/index.sqlite")
        )
        let orchestrator = try DeepResearchActor(
            vaultRootURL: vaultRoot,
            checkpointDirectoryURL: containerRoot.appendingPathComponent("ResearchCheckpoints")
        )

        // Create a real note + an unhydrated `.icloud` placeholder stub inside `Projects/Essays/`.
        let essaysFolder = vaultRoot.appendingPathComponent("Projects/Essays", isDirectory: true)
        try FileManager.default.createDirectory(at: essaysFolder, withIntermediateDirectories: true)
        try Data("stub".utf8).write(to: essaysFolder.appendingPathComponent(".2026-05-01_old.md.icloud"))

        let longBody = (0..<8).map { idx in
            "Paragraph \(idx): " + String(repeating: "Archival manuscript literary comparison for author@example.org. ", count: 80)
        }.joined(separator: "\n\n")
        _ = try await vault.beginTurnWrite(
            relativePath: "Projects/Essays/draft_one.md",
            existingExpectedRevision: nil,
            userPrompt: longBody
        )
        _ = try await index.scanVault()

        // 2. Unapproved cloud-stub presence blocks run until user approves download count.
        do {
            _ = try await orchestrator.runOrResume(
                scope: .projectFolder(folderPrefix: "Projects/Essays"),
                researchQuestion: "Compare manuscript themes",
                backend: .onDeviceStatelessMicroBatch { prompt, _ in "Summary: \(prompt.count)" },
                vault: vault,
                index: index,
                userApprovedCloudStubDownload: false
            )
            XCTFail("Expected cloudStubDownloadApprovalRequired")
        } catch let err as DeepResearchError {
            XCTAssertEqual(err, .cloudStubDownloadApprovalRequired(unhydratedStubCount: 1))
        }

        // 3. Cloud Deep Research requires mandatory `"Review what will be sent"` confirmation before batch #1 opens any socket.
        let gate = EgressGate(
            priceTable: [ModelPricingRow(modelID: "gemini-flash-free-tier", inputUSDPerMillion: 0, outputUSDPerMillion: 0)],
            explicitFreeModelAllowlist: ["gemini-flash-free-tier"],
            redactPersonalNames: false
        )
        await gate.grantConsent(forHost: "generativelanguage.googleapis.com")

        do {
            _ = try await orchestrator.runOrResume(
                scope: .projectFolder(folderPrefix: "Projects/Essays"),
                researchQuestion: "Compare manuscript themes",
                backend: .cloudSingleModelViaEgressGate(
                    destinationHost: "generativelanguage.googleapis.com",
                    modelID: "gemini-flash-free-tier",
                    egressGate: gate,
                    activeReferenceURLInputs: [],
                    responder: { _, _ in CloudBatchStepOutput(summaryText: "Unused") }
                ),
                vault: vault,
                index: index,
                userApprovedCloudStubDownload: true,
                userApprovedMandatoryRedactionReview: false
            )
            XCTFail("Expected mandatoryPreSendRedactionReviewRequired")
        } catch let err as DeepResearchError {
            if case .mandatoryPreSendRedactionReviewRequired(let preview) = err {
                XCTAssertTrue(preview.requiresMandatoryUserReview)
                XCTAssertTrue(preview.redactedText.contains("[REDACTED_EMAIL]"))
            } else {
                XCTFail("Unexpected error: \(err)")
            }
        }

        // 4. On-device stateless micro-batches strictly stay <= `2,200` input + `600` output (`<= 4,096` `TN3193`).
        let onDeviceReport = try await orchestrator.runOrResume(
            scope: .singleConversation(relativePath: "Projects/Essays/draft_one.md"),
            researchQuestion: "Identify recurring narrative motifs",
            backend: .onDeviceStatelessMicroBatch { statelessPrompt, maxOutput in
                let inTokens = TokenEstimator.estimateTokens(for: statelessPrompt)
                XCTAssertLessThanOrEqual(inTokens, DeepResearchActor.maxMicroBatchInputTokens)
                XCTAssertEqual(maxOutput, DeepResearchActor.maxMicroBatchOutputTokens)
                XCTAssertLessThanOrEqual(inTokens + maxOutput, TN3193TokenBudget.hardOnDeviceSessionLimit)
                return "Stateless micro-batch motif summary."
            },
            vault: vault,
            index: index,
            userApprovedCloudStubDownload: true
        )
        XCTAssertGreaterThanOrEqual(onDeviceReport.executedMapBatchCount, 2)
        XCTAssertTrue(onDeviceReport.outputRelativePath.hasPrefix("Projects/Essays/_research/"))
        XCTAssertTrue(onDeviceReport.synthesizedNote.frontmatter.aiGeneratedContent)
    }

    func testCloudPrivateFolderExclusionInterrupted429CheckpointResumeAndCitingResearchLookup() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m4c-resume-\(UUID().uuidString)", isDirectory: true)
        let vaultRoot = tempDir.appendingPathComponent("Vault", isDirectory: true)
        let containerRoot = tempDir.appendingPathComponent("Container", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        let vault = VaultActor(vaultRootURL: vaultRoot)
        let index = try VaultIndexActor(
            vaultRootURL: vaultRoot,
            databaseURL: containerRoot.appendingPathComponent("Index/index.sqlite")
        )
        let orchestrator = try DeepResearchActor(
            vaultRootURL: vaultRoot,
            checkpointDirectoryURL: containerRoot.appendingPathComponent("ResearchCheckpoints")
        )

        // Write two public notes (sized so they split into >= 2 micro-batches) AND one `cloud_private: true` note inside the same folder tree.
        let note1 = try await vault.beginTurnWrite(
            relativePath: "Projects/Research/note_alpha.md",
            existingExpectedRevision: nil,
            userPrompt: String(repeating: "Alpha archival coastal settlement chronicle paragraph. ", count: 260)
        )
        let note2 = try await vault.beginTurnWrite(
            relativePath: "Projects/Research/note_beta.md",
            existingExpectedRevision: nil,
            userPrompt: String(repeating: "Beta nineteenth-century maritime literary letters analysis. ", count: 260)
        )
        let privateNote = ParsedVaultNote(
            frontmatter: NoteFrontmatter(pinned: false, cloudPrivate: true),
            body: "# Private Journal\nSECRET_CLOUD_PRIVATE_TEXT_MUST_NEVER_ENTER_BATCH"
        )
        try await vault.writeCompleteNote(
            relativePath: "Projects/Research/PrivateSubfolder/sealed.md",
            note: privateNote
        )

        _ = try await index.scanVault()

        let gate = EgressGate(
            priceTable: [ModelPricingRow(modelID: "gemini-flash-free-tier", inputUSDPerMillion: 0, outputUSDPerMillion: 0)],
            explicitFreeModelAllowlist: ["gemini-flash-free-tier"],
            redactPersonalNames: false
        )
        await gate.grantConsent(forHost: "generativelanguage.googleapis.com")

        let tracker = BatchCallTracker(failOnSecondCallWith429: true)
        let sharedRunID = UUID()

        // 1. First run executes Batch #1, checkpoints it to disk, then hits HTTP `429` on Batch #2 and pauses cleanly!
        do {
            _ = try await orchestrator.runOrResume(
                runID: sharedRunID,
                scope: .projectFolder(folderPrefix: "Projects/Research"),
                researchQuestion: "Synthesise coastal and maritime literary themes",
                backend: .cloudSingleModelViaEgressGate(
                    destinationHost: "generativelanguage.googleapis.com",
                    modelID: "gemini-flash-free-tier",
                    egressGate: gate,
                    activeReferenceURLInputs: ["https://www.google.com/"],
                    responder: { approved, webOn in
                        await tracker.nextResponse(payload: approved.redactedText, webEnabled: webOn)
                    }
                ),
                vault: vault,
                index: index,
                userApprovedMandatoryRedactionReview: true
            )
            XCTFail("Expected pausedAtCheckpointOnFreeModelHardStop")
        } catch let err as DeepResearchError {
            if case .pausedAtCheckpointOnFreeModelHardStop(let pausedID, let completed, let total, let code) = err {
                XCTAssertEqual(pausedID, sharedRunID)
                XCTAssertEqual(completed, 1)
                XCTAssertGreaterThanOrEqual(total, 2)
                XCTAssertEqual(code, 429)
            } else {
                XCTFail("Unexpected error: \(err)")
            }
        }

        // Verify checkpoint JSON exists on disk with 1 completed batch summary.
        let savedCkpt = try await orchestrator.loadCheckpoint(runID: sharedRunID)
        XCTAssertEqual(savedCkpt?.completedBatchSummaries.count, 1)

        // 2. Resume the exact `sharedRunID` after rate-limit window clears: Batch #1 must be skipped (`resumedSkippedBatchCount == 1`)!
        await tracker.disableFailureForResume()
        let finalReport = try await orchestrator.runOrResume(
            runID: sharedRunID,
            scope: .projectFolder(folderPrefix: "Projects/Research"),
            researchQuestion: "Synthesise coastal and maritime literary themes",
            backend: .cloudSingleModelViaEgressGate(
                destinationHost: "generativelanguage.googleapis.com",
                modelID: "gemini-flash-free-tier",
                egressGate: gate,
                activeReferenceURLInputs: ["https://www.google.com/"],
                responder: { approved, webOn in
                    await tracker.nextResponse(payload: approved.redactedText, webEnabled: webOn)
                }
            ),
            vault: vault,
            index: index,
            userApprovedMandatoryRedactionReview: true
        )

        XCTAssertEqual(finalReport.resumedSkippedBatchCount, 1)
        XCTAssertGreaterThanOrEqual(finalReport.executedMapBatchCount, 1)

        // Verify `cloud_private: true` text NEVER entered any cloud payload!
        let allPayloads = await tracker.payloads()
        XCTAssertTrue(allPayloads.allSatisfy { !$0.contains("SECRET_CLOUD_PRIVATE_TEXT_MUST_NEVER_ENTER_BATCH") })

        // Verify final `_research/*.md` file has plain `Sources:` footer, `ai_generated: true`, and cited note UUIDs.
        XCTAssertFalse(finalReport.synthesizedNote.frontmatter.pinned)
        XCTAssertTrue(finalReport.synthesizedNote.frontmatter.aiGeneratedContent)
        XCTAssertTrue(finalReport.synthesizedNote.body.contains("Sources:\n- Australian Literary Archive (https://www.nla.gov.au)"))
        XCTAssertTrue(finalReport.citedNoteIDs.contains(note1.frontmatter.id))
        XCTAssertTrue(finalReport.citedNoteIDs.contains(note2.frontmatter.id))
        XCTAssertFalse(finalReport.citedNoteIDs.contains(privateNote.frontmatter.id))

        // Verify `File > Delete Note…` provenance helper locates the citing `_research/*.md` report!
        let citingFiles = DeepResearchActor.findResearchSynthesesCiting(
            noteID: note1.frontmatter.id,
            vaultRootURL: vaultRoot
        )
        XCTAssertEqual(citingFiles, [finalReport.outputRelativePath])
    }
}
