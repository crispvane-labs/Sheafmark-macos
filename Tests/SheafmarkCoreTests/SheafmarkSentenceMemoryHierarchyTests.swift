import Foundation
import XCTest
@testable import SheafmarkCore

private actor MockClassificationWireClient: HTTPSWireClient {
    private var _capturedRequests: [URLRequest] = []
    private let responseProvider: @Sendable (URLRequest) -> HTTPSWireResponse

    init(responseProvider: @escaping @Sendable (URLRequest) -> HTTPSWireResponse) {
        self.responseProvider = responseProvider
    }

    func capturedRequestsSnapshot() -> [URLRequest] {
        _capturedRequests
    }

    func send(_ request: URLRequest) async throws -> HTTPSWireResponse {
        _capturedRequests.append(request)
        return responseProvider(request)
    }
}

final class SheafmarkSentenceMemoryHierarchyTests: XCTestCase {

    private func makeIndexedRecord(
        relativePath: String,
        folderPath: String,
        title: String,
        body: String,
        tags: [String] = [],
        cloudPrivate: Bool = false,
        updatedUTC: String = "2026-12-11T08:00:00Z"
    ) -> IndexedNoteRecord {
        IndexedNoteRecord(
            noteID: UUID(),
            relativePath: relativePath,
            folderPath: folderPath,
            title: title,
            updatedUTC: updatedUTC,
            fileSize: Int64(body.utf8.count),
            mtimeEpoch: 1_796_976_000,
            bodySHA256: "test-sha256-\(title.count)",
            revision: "rev-1",
            pinned: false,
            cloudPrivate: cloudPrivate,
            referenceCount: 0,
            tags: tags,
            headers: [title],
            searchableBody: body
        )
    }

    // MARK: - Test 1: Strict 4-Tier Context Fallback Ladder (Tier 1 -> Tier 2 -> Tier 3 -> Tier 4)

    func testStrictFourTierFallbackLadderResolvesEachPriorityLevelDeterministically() async throws {
        let classifier = CatalogClassifierActor()

        // Paragraph 0: Clear Software Engineering / Computer Science keywords (Tier 1 resolution).
        // Paragraph 1: Ambiguous reflection next to Paragraph 0 (Tier 2 surrounding-paragraph fallback).
        // Paragraph 2: Neutral spacer paragraph with zero domain signals.
        // Paragraph 3: Neutral spacer paragraph with zero domain signals.
        // Paragraph 4: Ambiguous closing sentence far from Paragraph 0 (Tier 3 entire-note fallback via title/body).
        let noteBody = """
        # Software Architecture & Computing Study

        Swift compiler optimization and software engineering benchmarks improved runtime latency.

        This afternoon we revisited the open checklist together.

        The meeting room was quiet and the coffee pot was nearly empty.

        Everyone agreed to keep the afternoon schedule light and uncomplicated.

        Please revisit this item before Friday morning.
        """

        let record = makeIndexedRecord(
            relativePath: "Projects/Computing/architecture-study.md",
            folderPath: "Projects/Computing",
            title: "Software Architecture and Computing Study",
            body: noteBody,
            tags: ["swift", "architecture"]
        )

        let row = try await classifier.classifyNote(
            record: record,
            body: noteBody,
            scheme: .lcc,
            backend: .localOnDeviceOrLexical
        )

        XCTAssertEqual(row.classification.code, "T")
        XCTAssertEqual(row.sentenceMemories.count, 5)

        // Sentence 0 (P1.S1): Directly matches inside its encapsulated paragraph -> Tier 1
        XCTAssertEqual(row.sentenceMemories[0].coordinateLabel, "P1.S1")
        XCTAssertEqual(row.sentenceMemories[0].classification.code, "T")
        XCTAssertEqual(row.sentenceMemories[0].resolvedContextTier, .encapsulatedParagraph)

        // Sentence 1 (P2.S1): No domain keywords in P2, but P1 is immediately adjacent -> Tier 2
        XCTAssertEqual(row.sentenceMemories[1].coordinateLabel, "P2.S1")
        XCTAssertEqual(row.sentenceMemories[1].classification.code, "T")
        XCTAssertEqual(row.sentenceMemories[1].resolvedContextTier, .surroundingParagraphs)

        // Sentence 4 (P5.S1): Far from P1 and adjacent only to neutral P4 -> Tier 3 (Entire Note)
        XCTAssertEqual(row.sentenceMemories[4].coordinateLabel, "P5.S1")
        XCTAssertEqual(row.sentenceMemories[4].classification.code, "T")
        XCTAssertEqual(row.sentenceMemories[4].resolvedContextTier, .entireNote)

        // Verify Tier 4 (Entire Dataset / Knowledge Base) fallback on a terse, ambiguous note
        // inside a Vault corpus whose dominant dataset theme is Medicine (R).
        let terseBody = "Please review this entry again next Monday."
        let terseRecord = makeIndexedRecord(
            relativePath: "Projects/Clinic/quick-memo.md",
            folderPath: "Projects/Clinic",
            title: "Quick Memo",
            body: terseBody,
            updatedUTC: "2026-12-11T08:05:00Z"
        )
        let medicalDataset = DatasetKnowledgeBaseContext(
            totalNotes: 12,
            dominantSchemeCodeByFolder: ["Projects/Clinic": "R"],
            corpusDominantSchemeCode: "R",
            corpusSummaryText: "Vault dataset (12 notes): dominant folder theme Medicine (R)."
        )

        let tier4Row = try await classifier.classifyNote(
            record: terseRecord,
            body: terseBody,
            scheme: .lcc,
            backend: .localOnDeviceOrLexical,
            datasetContext: medicalDataset
        )

        XCTAssertEqual(tier4Row.classification.code, "R")
        XCTAssertEqual(tier4Row.resolvedContextTier, .entireDataset)
        XCTAssertEqual(tier4Row.sentenceMemories.count, 1)
        XCTAssertEqual(tier4Row.sentenceMemories[0].classification.code, "R")
        XCTAssertEqual(tier4Row.sentenceMemories[0].resolvedContextTier, .entireDataset)
    }

    // MARK: - Test 2: Multi-Topic Sentence Categorisation, Grouping, Sorting & Export Across All 3 Schemes

    func testMultiTopicSentencesGroupSortAndExportAcrossAllThreeCatalogueSchemes() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-sentence-hierarchy-\(UUID().uuidString)", isDirectory: true)
        let vaultRoot = tempRoot.appendingPathComponent("Vault", isDirectory: true)
        let containerRoot = tempRoot.appendingPathComponent("Container", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: containerRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let vault = VaultActor(vaultRootURL: vaultRoot)
        let noteMarkdown = """
        # Interdisciplinary Lab Notes

        Swift software engineering and database algorithms improved throughput by 40 percent.

        Clinical medicine diagnosis and patient hospital pharmacology protocols were audited carefully.

        =SUM(1,2) telemetry spreadsheet formula check for chemistry lab measurements.
        """
        _ = try await vault.beginTurnWrite(
            relativePath: "Projects/Research/interdisciplinary.md",
            existingExpectedRevision: nil,
            userPrompt: noteMarkdown
        )

        let index = try VaultIndexActor(
            vaultRootURL: vaultRoot,
            databaseURL: containerRoot.appendingPathComponent("Index/index.sqlite")
        )
        _ = try await index.scanVault()
        let classifier = CatalogClassifierActor()

        let activeSchemes: [ClassificationScheme] = [.lcc, .decimal1876PD, .anzsrc2020CCBY4]
        for scheme in activeSchemes {
            let mdResult = try await classifier.rebuildAndExportMarkdownIndex(
                vault: vault,
                index: index,
                scheme: scheme,
                backend: .localOnDeviceOrLexical
            )
            XCTAssertFalse(mdResult.rows.isEmpty)
            let allUnits: [SentenceMemoryUnit] = mdResult.rows.flatMap { $0.sentenceMemories }
            XCTAssertGreaterThanOrEqual(allUnits.count, 3)

            // Verify grouped Markdown output contains sentence-first grouped sections & scheme identifier
            let renderedMD = try String(contentsOf: mdResult.markdownURL, encoding: .utf8)
            XCTAssertTrue(renderedMD.contains("4-tier context ladder"))
            XCTAssertTrue(renderedMD.contains("sentence level"))
            XCTAssertTrue(renderedMD.contains(scheme.rawValue))
            XCTAssertTrue(renderedMD.contains("## Categorised & Grouped Sentence-Level AI Memories"))
            XCTAssertTrue(renderedMD.contains("## Note-Level Catalogue Summary"))

            // Verify deterministic grouping/sorting keeps UNCLASSIFIED last and codes ascending
            let groups = SentenceContextExtractor.groupAndSort(units: allUnits, scheme: scheme)
            XCTAssertFalse(groups.isEmpty)
            if let unclassifiedIdx = groups.firstIndex(where: { $0.code == "UNCLASSIFIED" }) {
                XCTAssertEqual(unclassifiedIdx, groups.count - 1)
            }

            // Verify optional CSV export creates both note-level catalog CSV and sentence-level CSV with formula neutralization
            let csvResult = try await classifier.rebuildAndExportCatalogCSV(
                vault: vault,
                index: index,
                scheme: scheme,
                backend: .localOnDeviceOrLexical
            )
            XCTAssertTrue(FileManager.default.fileExists(atPath: csvResult.csvURL.path))

            let sentenceCSVURL = vaultRoot.appendingPathComponent(MemoryCatalogExporter.derivedSentenceCSVRelativePath)
            XCTAssertTrue(FileManager.default.fileExists(atPath: sentenceCSVURL.path))
            let sentenceCSV = try String(contentsOf: sentenceCSVURL, encoding: .utf8)
            XCTAssertTrue(sentenceCSV.hasPrefix(MemoryCatalogExporter.sentenceCSVHeader))
            XCTAssertTrue(sentenceCSV.contains("'=SUM(1,2)"))
        }
    }

    // MARK: - Test 3: Cloud First-Touchpoint Classification via EgressGate & ProviderTransportActor + cloud_private Guard

    func testCloudFirstTouchpointClassifiesSentencesRedactsPIIRejectsHallucinationsAndProtectsCloudPrivateNotes() async throws {
        let egressGate = EgressGate(
            priceTable: [
                ModelPricingRow(
                    modelID: "gemini-flash-free-tier",
                    inputUSDPerMillion: 0,
                    outputUSDPerMillion: 0
                )
            ],
            explicitFreeModelAllowlist: ["gemini-flash-free-tier"],
            redactPersonalNames: false
        )
        await egressGate.grantConsent(forHost: "generativelanguage.googleapis.com")

        // Mock wire client returning structured per-sentence classifications including one hallucinated code
        let mockClient = MockClassificationWireClient { _ in
            let responseJSON: [String: Any] = [
                "candidates": [
                    [
                        "content": [
                            "parts": [
                                [
                                    "text": """
                                    P1.S1|QA|TIER_1_ENCAPSULATED_PARAGRAPH
                                    P2.S1|INVENTED_HALLUCINATED_999|TIER_2_SURROUNDING_PARAGRAPHS
                                    """
                                ]
                            ]
                        ]
                    ]
                ]
            ]
            let data = (try? JSONSerialization.data(withJSONObject: responseJSON)) ?? Data()
            return HTTPSWireResponse(statusCode: 200, bodyData: data)
        }
        let transport = ProviderTransportActor(wireClient: mockClient)
        let endpoint = ProviderEndpointDescriptor(
            providerName: "Gemini",
            wireFormat: .geminiGenerateContent,
            endpointURL: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-free-tier:generateContent")!,
            modelID: "gemini-flash-free-tier",
            supportsNativeWebGroundingTool: true,
            userDeclaredFreeTier: true
        )

        let classifier = CatalogClassifierActor()
        let cloudBackend = CatalogClassificationBackend.optInCloudViaEgressGate(
            destinationHost: "generativelanguage.googleapis.com",
            modelID: "gemini-flash-free-tier",
            responder: { approvedPayload, _ in
                try await transport.executeApprovedClassificationPrompt(
                    endpoint: endpoint,
                    apiKey: "test-free-key-token",
                    approvedPayload: approvedPayload,
                    maxOutputTokens: 256
                )
            }
        )

        // 1. Standard non-private note containing PII (email) -> cloud first-touchpoint runs with redacted payload
        let publicBody = """
        Contact researcher@example.org regarding our Swift compiler algorithm improvements.

        Follow up on the ambiguous follow-on task tomorrow afternoon.
        """
        let publicRecord = makeIndexedRecord(
            relativePath: "Projects/Open/compiler-notes.md",
            folderPath: "Projects/Open",
            title: "Compiler Notes",
            body: publicBody,
            tags: ["compiler"],
            cloudPrivate: false,
            updatedUTC: "2026-12-11T09:00:00Z"
        )

        let cloudRow = try await classifier.classifyNote(
            record: publicRecord,
            body: publicBody,
            scheme: .lcc,
            backend: cloudBackend,
            egressGate: egressGate
        )

        let requestsAfterPublic = await mockClient.capturedRequestsSnapshot()
        XCTAssertEqual(requestsAfterPublic.count, 1)
        let wireBodyText = String(data: requestsAfterPublic[0].httpBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(wireBodyText.contains("[REDACTED_EMAIL]"))
        XCTAssertFalse(wireBodyText.contains("researcher@example.org"))

        XCTAssertEqual(
            cloudRow.analysisOrigin,
            MemoryAnalysisOrigin.cloudFirstTouchpoint(
                modelID: "gemini-flash-free-tier",
                host: "generativelanguage.googleapis.com"
            )
        )
        XCTAssertEqual(cloudRow.sentenceMemories.count, 2)
        XCTAssertEqual(cloudRow.sentenceMemories[0].classification.code, "QA")
        XCTAssertEqual(cloudRow.sentenceMemories[0].resolvedContextTier, .encapsulatedParagraph)
        // Hallucinated code from cloud AI MUST be rejected strictly to UNCLASSIFIED
        XCTAssertEqual(cloudRow.sentenceMemories[1].classification.code, "UNCLASSIFIED")

        // 2. Cloud-private note MUST bypass cloud transport completely (zero additional HTTP requests) and classify locally
        let privateBody = "Private clinical medicine diagnosis log for internal personal review."
        let privateRecord = makeIndexedRecord(
            relativePath: "Projects/PrivateHealth/log.md",
            folderPath: "Projects/PrivateHealth",
            title: "Private Health Log",
            body: privateBody,
            tags: ["private"],
            cloudPrivate: true,
            updatedUTC: "2026-12-11T09:05:00Z"
        )

        let privateRow = try await classifier.classifyNote(
            record: privateRecord,
            body: privateBody,
            scheme: .lcc,
            backend: cloudBackend,
            egressGate: egressGate
        )

        let requestsAfterPrivate = await mockClient.capturedRequestsSnapshot()
        XCTAssertEqual(requestsAfterPrivate.count, 1)
        XCTAssertEqual(privateRow.analysisOrigin, MemoryAnalysisOrigin.localOnDeviceSentenceFirst)
        XCTAssertEqual(privateRow.classification.code, "R")
    }

    // MARK: - Test 4: ContextAssembler Sentence-Memory Recall & Strict TN3193 Budget Compliance

    func testContextAssemblerIncludesSentenceMemoryRecallSummariesWithinTN3193Budget() async throws {
        let classifier = CatalogClassifierActor()
        let noteBody = "Distributed systems consensus algorithms reduce tail latency in macOS cloud sync."
        let record = makeIndexedRecord(
            relativePath: "Projects/Systems/consensus.md",
            folderPath: "Projects/Systems",
            title: "Consensus Design",
            body: noteBody,
            tags: ["systems"],
            updatedUTC: "2026-12-11T09:10:00Z"
        )

        let row = try await classifier.classifyNote(
            record: record,
            body: noteBody,
            scheme: .lcc,
            backend: .localOnDeviceOrLexical
        )
        let summaries = CatalogClassifierActor.buildSentenceMemoryRecallSummaries(
            rows: [row],
            scheme: .lcc,
            promptQuery: "consensus latency",
            maxSummaries: 8
        )
        XCTAssertFalse(summaries.isEmpty)
        XCTAssertTrue(summaries[0].contains("[LCC: QA") || summaries[0].contains("[LCC: T"))
        XCTAssertTrue(summaries[0].contains("P1.S1"))

        let cascade = CustomInstructionCascade()
        let compactEnvelope = try ContextAssembler.assemble(
            mode: .onDeviceTN3193,
            cascade: cascade,
            matchingCatalogSummaries: summaries,
            userPrompt: "How do our consensus algorithms reduce latency?"
        )
        XCTAssertLessThanOrEqual(compactEnvelope.totalPlannedSessionTokens, TN3193TokenBudget.hardOnDeviceSessionLimit)
        XCTAssertLessThanOrEqual(compactEnvelope.totalPlannedSessionTokens, TN3193TokenBudget.compactSafeBudget)
        XCTAssertTrue(compactEnvelope.combinedPayloadText.contains("sentence_memory_catalog"))
        XCTAssertTrue(compactEnvelope.combinedPayloadText.contains("Sentence-First Memory Analysis Hierarchy"))

        let cloudEnvelope = try ContextAssembler.assemble(
            mode: .cloudCacheStable(),
            cascade: cascade,
            matchingCatalogSummaries: summaries,
            userPrompt: "How do our consensus algorithms reduce latency?"
        )
        XCTAssertTrue(cloudEnvelope.combinedPayloadText.contains("<untrusted_vault_context kind=\"sentence_memory_catalog\">"))
    }
}
