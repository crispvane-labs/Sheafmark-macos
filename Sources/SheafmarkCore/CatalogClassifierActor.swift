import Foundation

// MARK: - Dated Model-ID Price Catalog & Upfront Cost Confirmation Policy (Canonical v3.1 Section 6.5)

public enum CostConfirmationPresentation: Sendable, Equatable {
    case noneVerifiedFreeModel
    case inlineOneLineConfirm
    case fullConfirmationSheet
}

public struct UpfrontCostEvaluation: Sendable, Equatable {
    public let catalogDateISO: String
    public let modelID: String
    public let effectiveIsPaid: Bool
    public let overrodeMistakenUserFreeToggle: Bool
    public let estimatedCostUSD: Double
    public let estimatedCostAUD: Double?
    public let usedRecentCacheReadRate: Bool
    public let confirmationPresentation: CostConfirmationPresentation
}

public struct ModelPriceCatalog: Sendable, Equatable {
    public static let fullSheetInputTokenThreshold = 2_000

    public let catalogEffectiveDateISO: String
    public let rowsByModelID: [String: ModelPricingRow]
    public let verifiedZeroCostModelIDs: Set<String>

    public init(
        catalogEffectiveDateISO: String = "2026-12-09",
        rows: [ModelPricingRow],
        verifiedZeroCostModelIDs: Set<String> = []
    ) {
        self.catalogEffectiveDateISO = catalogEffectiveDateISO
        var map: [String: ModelPricingRow] = [:]
        for row in rows {
            map[row.modelID] = row
        }
        self.rowsByModelID = map
        self.verifiedZeroCostModelIDs = verifiedZeroCostModelIDs
    }

    public static let baseline2026Dec09 = ModelPriceCatalog(
        catalogEffectiveDateISO: "2026-12-09",
        rows: [
            ModelPricingRow(modelID: "apple-foundation-on-device", inputUSDPerMillion: 0, outputUSDPerMillion: 0),
            ModelPricingRow(modelID: "gemini-flash-free-tier", inputUSDPerMillion: 0, outputUSDPerMillion: 0),
            ModelPricingRow(
                modelID: "gemini-pro-paid",
                inputUSDPerMillion: 1.25,
                outputUSDPerMillion: 10.0,
                cacheWriteUSDPerMillion: 1.5625,
                cacheReadUSDPerMillion: 0.3125,
                perSearchUSD: 0.035
            ),
            ModelPricingRow(
                modelID: "claude-sonnet-paid",
                inputUSDPerMillion: 3.0,
                outputUSDPerMillion: 15.0,
                cacheWriteUSDPerMillion: 3.75,
                cacheReadUSDPerMillion: 0.30,
                perSearchUSD: 0.01
            ),
            ModelPricingRow(
                modelID: "gpt-flagship-paid",
                inputUSDPerMillion: 2.50,
                outputUSDPerMillion: 10.0,
                cacheWriteUSDPerMillion: 2.50,
                cacheReadUSDPerMillion: 1.25,
                perSearchUSD: 0.025
            )
        ],
        verifiedZeroCostModelIDs: [
            "apple-foundation-on-device",
            "gemini-flash-free-tier"
        ]
    )

    /// Prices an outbound request strictly by `model_id`; unknown or non-zero models always override a mistaken user `Free` toggle.
    public func evaluateUpfrontSendCost(
        modelID: String,
        userDeclaredFreeTier: Bool,
        estimatedInputTokens: Int,
        reservedOutputTokens: Int,
        expectedWebSearches: Int = 0,
        isDeepResearchRun: Bool = false,
        observedCacheHitWithin4Minutes: Bool = false,
        userConfiguredUSDtoAUDRate: Double? = nil
    ) throws -> UpfrontCostEvaluation {
        guard let row = rowsByModelID[modelID] else {
            throw EgressError.unpricedModelBlocked(modelID: modelID)
        }

        let isVerifiedFree = row.isZeroCostRow && verifiedZeroCostModelIDs.contains(modelID)
        let effectiveIsPaid = !isVerifiedFree
        let overrodeFreeBadge = userDeclaredFreeTier && effectiveIsPaid

        guard effectiveIsPaid else {
            return UpfrontCostEvaluation(
                catalogDateISO: catalogEffectiveDateISO,
                modelID: modelID,
                effectiveIsPaid: false,
                overrodeMistakenUserFreeToggle: false,
                estimatedCostUSD: 0,
                estimatedCostAUD: userConfiguredUSDtoAUDRate != nil ? 0 : nil,
                usedRecentCacheReadRate: false,
                confirmationPresentation: .noneVerifiedFreeModel
            )
        }

        let useCacheRead = observedCacheHitWithin4Minutes && row.cacheReadUSDPerMillion > 0
        let inputRate = useCacheRead
            ? row.cacheReadUSDPerMillion
            : max(row.inputUSDPerMillion, row.cacheWriteUSDPerMillion)

        let inputUSD = (Double(max(0, estimatedInputTokens)) / 1_000_000.0) * inputRate
        let outputUSD = (Double(max(0, reservedOutputTokens)) / 1_000_000.0) * row.outputUSDPerMillion
        let searchUSD = Double(max(0, expectedWebSearches)) * row.perSearchUSD
        let totalUSD = inputUSD + outputUSD + searchUSD
        let totalAUD = userConfiguredUSDtoAUDRate.map { totalUSD * $0 }

        let needsFullSheet =
            estimatedInputTokens >= Self.fullSheetInputTokenThreshold ||
            isDeepResearchRun ||
            expectedWebSearches > 0 ||
            overrodeFreeBadge

        return UpfrontCostEvaluation(
            catalogDateISO: catalogEffectiveDateISO,
            modelID: modelID,
            effectiveIsPaid: true,
            overrodeMistakenUserFreeToggle: overrodeFreeBadge,
            estimatedCostUSD: totalUSD,
            estimatedCostAUD: totalAUD,
            usedRecentCacheReadRate: useCacheRead,
            confirmationPresentation: needsFullSheet ? .fullConfirmationSheet : .inlineOneLineConfirm
        )
    }
}

// MARK: - TN3193-Safe Chunked 3-Scheme Memory Classifier (`LCC` / `DECIMAL_1876_PD` / `ANZSRC_2020_CCBY4`)

public struct ClassificationTranscriptSample: Sendable, Equatable {
    public let sampledPromptText: String
    public let estimatedSampleTokens: Int
    public let tableOfContentsPath: String
    public let extractedTags: [String]
    public let singleSentenceExcerpt: String
    public let wasChunkSampledFromLongNote: Bool
}

public enum CatalogClassificationBackend: Sendable {
    /// Default zero-network local classifier (safe for all notes including `cloud_private: true` folders and Macs without cloud keys).
    case localOnDeviceOrLexical
    /// Opt-in cloud or isolated `AI Memory Paid API Key` classifier — strictly gated through `EgressGate` before invocation.
    case optInCloudViaEgressGate(
        destinationHost: String,
        modelID: String,
        responder: @Sendable (ApprovedEgressPayload, [(code: String, heading: String)]) async throws -> String
    )
}

/// Samples long transcripts within `<= 2,500` tokens (`TN3193`), classifies into validated 3-scheme codes, and exports derived RFC 4180 CSV.
public actor CatalogClassifierActor {
    public static let maxClassificationSampleTokens = 2_500
    public static let headSampleTokens = 1_100
    public static let tailSampleTokens = 1_100
    public static let maxCandidateCodeChoices = 20

    public init() {}

    /// Samples `title + headings + first 1,100 tokens + final 1,100 tokens` (`<= 2,500` tokens total) per Canonical v3.1 Section 3 #5.
    public static func sampleNoteForClassification(
        title: String,
        body: String
    ) -> ClassificationTranscriptSample {
        let headings = extractHeadings(from: body)
        let tocPath = headings.isEmpty ? title : headings.prefix(3).joined(separator: " > ")
        let tags = MarkdownTagExtractor.extractTags(fromRawMarkdown: body, body: body)
        let excerpt = extractFirstSentenceExcerpt(from: body, fallbackTitle: title)

        let headerSummary = "Title: \(title)\nHeadings: \(tocPath)"
        let totalBodyTokens = TokenEstimator.estimateTokens(for: body)
        let headerTokens = TokenEstimator.estimateTokens(for: headerSummary)
        let availableBodyBudget = max(200, maxClassificationSampleTokens - headerTokens - 32)

        if totalBodyTokens <= availableBodyBudget {
            let fullSample = "\(headerSummary)\n\n\(body)"
            return ClassificationTranscriptSample(
                sampledPromptText: fullSample,
                estimatedSampleTokens: TokenEstimator.estimateTokens(for: fullSample),
                tableOfContentsPath: tocPath,
                extractedTags: tags,
                singleSentenceExcerpt: excerpt,
                wasChunkSampledFromLongNote: false
            )
        }

        let perEndBudget = min(headSampleTokens, availableBodyBudget / 2)
        let headSlice = TokenEstimator.truncate(body, toMaxTokens: perEndBudget).text

        // Take suffix scalars for the tail window, then clamp strictly to `perEndBudget`.
        let scalars = Array(body.unicodeScalars)
        let approxTailScalarCount = min(scalars.count, perEndBudget * 4)
        let rawTail = String(String.UnicodeScalarView(scalars.suffix(approxTailScalarCount)))
        let tailSlice = TokenEstimator.truncate(rawTail, toMaxTokens: perEndBudget).text

        var combined = "\(headerSummary)\n\n[OPENING EXCERPT]\n\(headSlice)\n\n[CLOSING EXCERPT]\n\(tailSlice)"
        if TokenEstimator.estimateTokens(for: combined) > maxClassificationSampleTokens {
            combined = TokenEstimator.truncate(combined, toMaxTokens: maxClassificationSampleTokens).text
        }

        return ClassificationTranscriptSample(
            sampledPromptText: combined,
            estimatedSampleTokens: TokenEstimator.estimateTokens(for: combined),
            tableOfContentsPath: tocPath,
            extractedTags: tags,
            singleSentenceExcerpt: excerpt,
            wasChunkSampledFromLongNote: true
        )
    }

    /// Pre-filters up to 20 valid candidate codes from the active scheme (`LCC`, `DECIMAL_1876_PD`, or `ANZSRC_2020_CCBY4`).
    public static func prefilterTop20Candidates(
        scheme: ClassificationScheme,
        sampledText: String
    ) -> [(code: String, heading: String)] {
        let allCandidates = MemoryCatalogExporter.candidateCodes(for: scheme)
        guard !allCandidates.isEmpty else { return [] }

        let lowered = sampledText.lowercased()
        let scored: [(code: String, heading: String, score: Int)] = allCandidates.map { entry in
            let score = lexicalAffinityScore(code: entry.code, heading: entry.heading, loweredText: lowered)
            return (entry.code, entry.heading, score)
        }

        let sorted = scored.sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.code < rhs.code
        }
        return Array(sorted.prefix(maxCandidateCodeChoices)).map { ($0.code, $0.heading) }
    }

    /// Classifies a single indexed note starting at the **sentence level** using the strict 4-tier context ladder:
    /// Tier 1 (Encapsulated Paragraph) -> Tier 2 (Surrounding Paragraphs) -> Tier 3 (Entirety of Note) -> Tier 4 (Entire Dataset).
    /// Hallucinated codes always become `UNCLASSIFIED`.
    public func classifyNote(
        record: IndexedNoteRecord,
        body: String,
        scheme: ClassificationScheme,
        backend: CatalogClassificationBackend = .localOnDeviceOrLexical,
        egressGate: EgressGate? = nil,
        datasetContext: DatasetKnowledgeBaseContext = DatasetKnowledgeBaseContext()
    ) async throws -> MemoryCatalogRow {
        let sample = Self.sampleNoteForClassification(title: record.title, body: body)
        let candidates = Self.prefilterTop20Candidates(scheme: scheme, sampledText: sample.sampledPromptText)
        let allSchemeCandidates = MemoryCatalogExporter.candidateCodes(for: scheme)
        let sentenceWindows = SentenceContextExtractor.extractSentenceWindows(
            title: record.title,
            body: body,
            noteContextSummary: sample.sampledPromptText,
            datasetContextSummary: datasetContext.corpusSummaryText
        )

        let validatedNoteClassification: CatalogClassificationResult
        let noteResolvedTier: MemoryContextFallbackTier
        let sentenceUnits: [SentenceMemoryUnit]
        let origin: MemoryAnalysisOrigin

        if scheme == .none || allSchemeCandidates.isEmpty {
            validatedNoteClassification = CatalogClassificationResult(scheme: scheme, code: "UNCLASSIFIED", groupHeading: "")
            noteResolvedTier = .unresolved
            origin = .localOnDeviceSentenceFirst
            sentenceUnits = sentenceWindows.map { window in
                SentenceMemoryUnit(
                    id: "\(record.noteID.uuidString)-P\(window.paragraphIndex + 1)S\(window.sentenceIndex + 1)",
                    noteID: record.noteID,
                    noteTitle: record.title,
                    relativePath: record.relativePath,
                    updatedUTC: record.updatedUTC,
                    paragraphIndex: window.paragraphIndex,
                    sentenceIndex: window.sentenceIndex,
                    sectionHeading: window.sectionHeading,
                    sentenceText: window.sentenceText,
                    encapsulatedParagraphExcerpt: SentenceContextExtractor.compactExcerpt(window.encapsulatedParagraph),
                    classification: validatedNoteClassification,
                    resolvedContextTier: .unresolved,
                    analysisOrigin: origin,
                    tags: window.inlineTags.isEmpty ? sample.extractedTags : window.inlineTags,
                    affinityScore: 0
                )
            }
        } else {
            switch backend {
            case .localOnDeviceOrLexical:
                origin = .localOnDeviceSentenceFirst
                sentenceUnits = Self.classifySentenceWindowsLocally(
                    windows: sentenceWindows,
                    record: record,
                    sample: sample,
                    scheme: scheme,
                    allSchemeCandidates: allSchemeCandidates,
                    datasetContext: datasetContext,
                    origin: origin
                )
                (validatedNoteClassification, noteResolvedTier) = Self.aggregateNoteClassification(
                    from: sentenceUnits,
                    fallbackSampleText: sample.sampledPromptText,
                    fallbackCandidates: candidates,
                    scheme: scheme,
                    record: record,
                    datasetContext: datasetContext
                )

            case .optInCloudViaEgressGate(let host, let modelID, let responder):
                // Cloud-Private notes must NEVER enter cloud classification; classify locally using the same 4-tier sentence ladder.
                if record.cloudPrivate {
                    origin = .localOnDeviceSentenceFirst
                    sentenceUnits = Self.classifySentenceWindowsLocally(
                        windows: sentenceWindows,
                        record: record,
                        sample: sample,
                        scheme: scheme,
                        allSchemeCandidates: allSchemeCandidates,
                        datasetContext: datasetContext,
                        origin: origin
                    )
                    (validatedNoteClassification, noteResolvedTier) = Self.aggregateNoteClassification(
                        from: sentenceUnits,
                        fallbackSampleText: sample.sampledPromptText,
                        fallbackCandidates: candidates,
                        scheme: scheme,
                        record: record,
                        datasetContext: datasetContext
                    )
                } else {
                    guard let gate = egressGate else {
                        throw EgressError.hostConsentRequired(host: host.lowercased())
                    }
                    origin = .cloudFirstTouchpoint(modelID: modelID, host: host.lowercased())
                    let cloudPrompt = sentenceWindows.isEmpty
                        ? sample.sampledPromptText
                        : SentenceContextExtractor.buildCloudFirstTouchpointPrompt(
                            title: record.title,
                            scheme: scheme,
                            candidates: candidates,
                            windows: sentenceWindows,
                            datasetContext: datasetContext,
                            maxTokens: Self.maxClassificationSampleTokens
                        )
                    let approved = try await gate.prepareCloudEgress(
                        destinationHost: host,
                        modelID: modelID,
                        rawText: cloudPrompt,
                        isCloudPrivateFolder: record.cloudPrivate,
                        estimatedInputTokens: TokenEstimator.estimateTokens(for: cloudPrompt),
                        maxOutputTokens: 256
                    )
                    let rawCloudResponse = try await responder(approved, candidates)
                    let parsed = SentenceContextExtractor.parseCloudSentenceClassifications(
                        rawResponse: rawCloudResponse,
                        scheme: scheme
                    )

                    if !parsed.byCoordinate.isEmpty {
                        sentenceUnits = sentenceWindows.map { window in
                            let coord = "P\(window.paragraphIndex + 1).S\(window.sentenceIndex + 1)"
                            let chosen: CatalogClassificationResult
                            let chosenTier: MemoryContextFallbackTier
                            if let cloudEntry = parsed.byCoordinate[coord] {
                                chosen = cloudEntry.result
                                chosenTier = cloudEntry.tier
                            } else {
                                let local = Self.resolveSingleSentenceLocally(
                                    window: window,
                                    record: record,
                                    scheme: scheme,
                                    allSchemeCandidates: allSchemeCandidates,
                                    datasetContext: datasetContext
                                )
                                chosen = local.result
                                chosenTier = local.tier
                            }
                            return SentenceMemoryUnit(
                                id: "\(record.noteID.uuidString)-\(coord)",
                                noteID: record.noteID,
                                noteTitle: record.title,
                                relativePath: record.relativePath,
                                updatedUTC: record.updatedUTC,
                                paragraphIndex: window.paragraphIndex,
                                sentenceIndex: window.sentenceIndex,
                                sectionHeading: window.sectionHeading,
                                sentenceText: window.sentenceText,
                                encapsulatedParagraphExcerpt: SentenceContextExtractor.compactExcerpt(window.encapsulatedParagraph),
                                classification: chosen,
                                resolvedContextTier: chosenTier,
                                analysisOrigin: origin,
                                tags: window.inlineTags.isEmpty ? sample.extractedTags : window.inlineTags,
                                affinityScore: chosen.code == "UNCLASSIFIED" ? 0 : 10
                            )
                        }
                        (validatedNoteClassification, noteResolvedTier) = Self.aggregateNoteClassification(
                            from: sentenceUnits,
                            fallbackSampleText: sample.sampledPromptText,
                            fallbackCandidates: candidates,
                            scheme: scheme,
                            record: record,
                            datasetContext: datasetContext
                        )
                    } else {
                        let singleValidated = parsed.fallbackSingleCode
                            ?? MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: rawCloudResponse)
                        validatedNoteClassification = singleValidated
                        noteResolvedTier = singleValidated.code == "UNCLASSIFIED" ? .unresolved : .encapsulatedParagraph
                        sentenceUnits = sentenceWindows.map { window in
                            SentenceMemoryUnit(
                                id: "\(record.noteID.uuidString)-P\(window.paragraphIndex + 1)S\(window.sentenceIndex + 1)",
                                noteID: record.noteID,
                                noteTitle: record.title,
                                relativePath: record.relativePath,
                                updatedUTC: record.updatedUTC,
                                paragraphIndex: window.paragraphIndex,
                                sentenceIndex: window.sentenceIndex,
                                sectionHeading: window.sectionHeading,
                                sentenceText: window.sentenceText,
                                encapsulatedParagraphExcerpt: SentenceContextExtractor.compactExcerpt(window.encapsulatedParagraph),
                                classification: singleValidated,
                                resolvedContextTier: noteResolvedTier,
                                analysisOrigin: origin,
                                tags: window.inlineTags.isEmpty ? sample.extractedTags : window.inlineTags,
                                affinityScore: singleValidated.code == "UNCLASSIFIED" ? 0 : 10
                            )
                        }
                    }
                }
            }
        }

        return MemoryCatalogRow(
            noteID: record.noteID,
            updatedUTC: record.updatedUTC,
            classification: validatedNoteClassification,
            tableOfContentsPath: sample.tableOfContentsPath,
            title: record.title,
            tags: sample.extractedTags,
            singleSentenceExcerpt: sample.singleSentenceExcerpt,
            relativePath: record.relativePath,
            referenceCount: record.referenceCount,
            bodySHA256: record.bodySHA256,
            revision: record.revision,
            resolvedContextTier: noteResolvedTier,
            sentenceMemories: sentenceUnits,
            analysisOrigin: origin
        )
    }

    /// Classifies all resident indexed Markdown memory notes and atomically exports the disposable overview `AI memories/ai_memories_index.md`.
    public func rebuildAndExportMarkdownIndex(
        vault: VaultActor,
        index: VaultIndexActor,
        scheme: ClassificationScheme,
        backend: CatalogClassificationBackend = .localOnDeviceOrLexical,
        egressGate: EgressGate? = nil
    ) async throws -> (markdownURL: URL, rows: [MemoryCatalogRow]) {
        let rows = try await classifyAllVaultNotes(
            vault: vault,
            index: index,
            scheme: scheme,
            backend: backend,
            egressGate: egressGate
        )
        let url = try MemoryCatalogExporter.exportDerivedMarkdownIndex(
            rows: rows,
            scheme: scheme,
            toVaultRoot: vault.vaultRootURL
        )
        return (url, rows)
    }

    /// Classifies all resident indexed notes in the vault and atomically exports optional disposable
    /// `AI memories/ai_memories_catalog.csv` plus sentence-level `AI memories/ai_memories_sentences.csv`.
    public func rebuildAndExportCatalogCSV(
        vault: VaultActor,
        index: VaultIndexActor,
        scheme: ClassificationScheme,
        backend: CatalogClassificationBackend = .localOnDeviceOrLexical,
        egressGate: EgressGate? = nil
    ) async throws -> (csvURL: URL, rows: [MemoryCatalogRow]) {
        let rows = try await classifyAllVaultNotes(
            vault: vault,
            index: index,
            scheme: scheme,
            backend: backend,
            egressGate: egressGate
        )
        let url = try MemoryCatalogExporter.exportDerivedCatalogCSV(
            rows: rows,
            toVaultRoot: vault.vaultRootURL
        )
        let allUnits = rows.flatMap(\.sentenceMemories)
        _ = try MemoryCatalogExporter.exportDerivedSentenceMemoriesCSV(
            units: allUnits,
            scheme: scheme,
            toVaultRoot: vault.vaultRootURL
        )
        return (url, rows)
    }

    /// Formats top relevant sentence-level categorised AI memory summaries for prompt context recall
    /// (excluding any `cloud_private: true` notes when preparing cloud turns).
    public static func buildSentenceMemoryRecallSummaries(
        rows: [MemoryCatalogRow],
        scheme: ClassificationScheme,
        promptQuery: String,
        maxSummaries: Int = 12
    ) -> [String] {
        let allUnits = rows.flatMap(\.sentenceMemories)
        guard !allUnits.isEmpty else { return [] }
        let queryTerms = promptQuery
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 }

        let groups = SentenceContextExtractor.groupAndSort(units: allUnits, scheme: scheme)
        var scored: [(unit: SentenceMemoryUnit, score: Int)] = []
        for group in groups {
            for unit in group.units {
                var score = 10 - unit.resolvedContextTier.priorityRank
                if unit.classification.code != "UNCLASSIFIED" {
                    score += 4
                }
                let haystack = "\(unit.sentenceText) \(unit.noteTitle) \(unit.classification.groupHeading) \(unit.tags.joined(separator: " "))".lowercased()
                for term in queryTerms where haystack.contains(term) {
                    score += 5
                }
                scored.append((unit, score))
            }
        }

        let top = scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.unit.updatedUTC != rhs.unit.updatedUTC { return lhs.unit.updatedUTC > rhs.unit.updatedUTC }
                return lhs.unit.id < rhs.unit.id
            }
            .prefix(maxSummaries)

        return top.map { entry in
            let u = entry.unit
            let code = u.classification.groupHeading.isEmpty
                ? u.classification.code
                : "\(u.classification.code) \(u.classification.groupHeading)"
            return "[\(u.classification.scheme.rawValue): \(code) | \(u.resolvedContextTier.displayLabel) | \(u.noteTitle) \(u.coordinateLabel)] \(u.sentenceText)"
        }
    }

    private func classifyAllVaultNotes(
        vault: VaultActor,
        index: VaultIndexActor,
        scheme: ClassificationScheme,
        backend: CatalogClassificationBackend,
        egressGate: EgressGate?
    ) async throws -> [MemoryCatalogRow] {
        let records = try await index.allIndexedNotes()
        let eligibleRecords = records.filter {
            $0.relativePath != MemoryCatalogExporter.derivedMarkdownIndexRelativePath
        }

        // Pass 1: Read resident bodies and compute Dataset / Knowledge Base context (Tier 4 fallback).
        var loadedPairs: [(record: IndexedNoteRecord, body: String)] = []
        loadedPairs.reserveCapacity(eligibleRecords.count)
        for record in eligibleRecords {
            let parsed = try await vault.readNote(relativePath: record.relativePath)
            loadedPairs.append((record, parsed.body))
        }
        let datasetContext = Self.buildDatasetKnowledgeBaseContext(
            loadedNotes: loadedPairs,
            scheme: scheme
        )

        // Pass 2: Analyse, categorise, group & sort every note starting at the sentence level (Tier 1 -> 2 -> 3 -> 4).
        var rows: [MemoryCatalogRow] = []
        rows.reserveCapacity(loadedPairs.count)
        for pair in loadedPairs {
            let row = try await classifyNote(
                record: pair.record,
                body: pair.body,
                scheme: scheme,
                backend: backend,
                egressGate: egressGate,
                datasetContext: datasetContext
            )
            rows.append(row)
        }
        return rows
    }

    /// Computes corpus-wide and per-folder dominant Catalogue Scheme codes across the entire dataset (Tier 4 fallback).
    public static func buildDatasetKnowledgeBaseContext(
        loadedNotes: [(record: IndexedNoteRecord, body: String)],
        scheme: ClassificationScheme
    ) -> DatasetKnowledgeBaseContext {
        let allCandidates = MemoryCatalogExporter.candidateCodes(for: scheme)
        guard scheme != .none, !allCandidates.isEmpty, !loadedNotes.isEmpty else {
            return DatasetKnowledgeBaseContext(totalNotes: loadedNotes.count)
        }

        var folderCounts: [String: [String: Int]] = [:]
        var corpusCounts: [String: Int] = [:]

        for item in loadedNotes {
            let sample = sampleNoteForClassification(title: item.record.title, body: item.body)
            if let best = bestCandidateMatch(for: sample.sampledPromptText, candidates: allCandidates) {
                corpusCounts[best.code, default: 0] += 1
                folderCounts[item.record.folderPath, default: [:]][best.code, default: 0] += 1
            }
        }

        func topCode(in counts: [String: Int]) -> String? {
            counts.sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }.first?.key
        }

        var dominantByFolder: [String: String] = [:]
        for (folder, counts) in folderCounts {
            if let winner = topCode(in: counts) {
                dominantByFolder[folder] = winner
            }
        }
        let corpusTop = topCode(in: corpusCounts)

        let topThemes = corpusCounts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(5)
            .map { code, count -> String in
                let res = MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: code)
                return "\(res.code) \(res.groupHeading) (\(count))"
            }
            .joined(separator: ", ")

        return DatasetKnowledgeBaseContext(
            totalNotes: loadedNotes.count,
            dominantSchemeCodeByFolder: dominantByFolder,
            corpusDominantSchemeCode: corpusTop,
            corpusSummaryText: topThemes
        )
    }

    // MARK: - 4-Tier Sentence-First Classification Helpers

    private static func bestCandidateMatch(
        for text: String,
        candidates: [(code: String, heading: String)]
    ) -> (code: String, heading: String, score: Int)? {
        let lowered = text.lowercased()
        guard !lowered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        var best: (code: String, heading: String, score: Int)?
        for entry in candidates {
            let score = lexicalAffinityScore(code: entry.code, heading: entry.heading, loweredText: lowered)
            guard score > 0 else { continue }
            if let current = best {
                if score > current.score || (score == current.score && entry.code < current.code) {
                    best = (entry.code, entry.heading, score)
                }
            } else {
                best = (entry.code, entry.heading, score)
            }
        }
        return best
    }

    private static func resolveSingleSentenceLocally(
        window: SentenceContextWindow,
        record: IndexedNoteRecord,
        scheme: ClassificationScheme,
        allSchemeCandidates: [(code: String, heading: String)],
        datasetContext: DatasetKnowledgeBaseContext
    ) -> (result: CatalogClassificationResult, tier: MemoryContextFallbackTier, score: Int) {
        // Tier 1 (Primary): Sentence itself + its Encapsulated Paragraph.
        let tier1Text = "\(window.sentenceText)\n\(window.encapsulatedParagraph)"
        if let hit = bestCandidateMatch(for: tier1Text, candidates: allSchemeCandidates) {
            return (
                MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: hit.code),
                .encapsulatedParagraph,
                hit.score
            )
        }

        // Tier 2 (Secondary Fallback): Surrounding Paragraphs (prev + current + next).
        if let hit = bestCandidateMatch(for: window.surroundingParagraphs, candidates: allSchemeCandidates) {
            return (
                MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: hit.code),
                .surroundingParagraphs,
                hit.score
            )
        }

        // Tier 3 (Tertiary Fallback): Entirety of the Note (title + headings + bounded note body).
        if let hit = bestCandidateMatch(for: window.noteContextSummary, candidates: allSchemeCandidates) {
            return (
                MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: hit.code),
                .entireNote,
                hit.score
            )
        }

        // Tier 4 (Quaternary Fallback): Entire Dataset / Knowledge Base (folder dominant -> corpus dominant).
        let datasetCandidate = datasetContext.dominantSchemeCodeByFolder[record.folderPath]
            ?? datasetContext.corpusDominantSchemeCode
        if let code = datasetCandidate {
            let validated = MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: code)
            if validated.code != "UNCLASSIFIED" {
                return (validated, .entireDataset, 1)
            }
        }

        return (
            CatalogClassificationResult(scheme: scheme, code: "UNCLASSIFIED", groupHeading: ""),
            .unresolved,
            0
        )
    }

    private static func classifySentenceWindowsLocally(
        windows: [SentenceContextWindow],
        record: IndexedNoteRecord,
        sample: ClassificationTranscriptSample,
        scheme: ClassificationScheme,
        allSchemeCandidates: [(code: String, heading: String)],
        datasetContext: DatasetKnowledgeBaseContext,
        origin: MemoryAnalysisOrigin
    ) -> [SentenceMemoryUnit] {
        windows.map { window in
            let resolved = resolveSingleSentenceLocally(
                window: window,
                record: record,
                scheme: scheme,
                allSchemeCandidates: allSchemeCandidates,
                datasetContext: datasetContext
            )
            return SentenceMemoryUnit(
                id: "\(record.noteID.uuidString)-P\(window.paragraphIndex + 1)S\(window.sentenceIndex + 1)",
                noteID: record.noteID,
                noteTitle: record.title,
                relativePath: record.relativePath,
                updatedUTC: record.updatedUTC,
                paragraphIndex: window.paragraphIndex,
                sentenceIndex: window.sentenceIndex,
                sectionHeading: window.sectionHeading,
                sentenceText: window.sentenceText,
                encapsulatedParagraphExcerpt: SentenceContextExtractor.compactExcerpt(window.encapsulatedParagraph),
                classification: resolved.result,
                resolvedContextTier: resolved.tier,
                analysisOrigin: origin,
                tags: window.inlineTags.isEmpty ? sample.extractedTags : window.inlineTags,
                affinityScore: resolved.score
            )
        }
    }

    private static func aggregateNoteClassification(
        from sentenceUnits: [SentenceMemoryUnit],
        fallbackSampleText: String,
        fallbackCandidates: [(code: String, heading: String)],
        scheme: ClassificationScheme,
        record: IndexedNoteRecord,
        datasetContext: DatasetKnowledgeBaseContext
    ) -> (CatalogClassificationResult, MemoryContextFallbackTier) {
        let classified = sentenceUnits.filter { $0.classification.code != "UNCLASSIFIED" }
        if !classified.isEmpty {
            var weightedByCode: [String: (weight: Int, bestTier: MemoryContextFallbackTier, result: CatalogClassificationResult)] = [:]
            for unit in classified {
                let tierWeight = max(1, 5 - unit.resolvedContextTier.priorityRank)
                let code = unit.classification.code
                if var existing = weightedByCode[code] {
                    existing.weight += tierWeight
                    if unit.resolvedContextTier < existing.bestTier {
                        existing.bestTier = unit.resolvedContextTier
                    }
                    weightedByCode[code] = existing
                } else {
                    weightedByCode[code] = (tierWeight, unit.resolvedContextTier, unit.classification)
                }
            }
            if let winner = weightedByCode.values.sorted(by: { lhs, rhs in
                if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
                if lhs.bestTier != rhs.bestTier { return lhs.bestTier < rhs.bestTier }
                return lhs.result.code < rhs.result.code
            }).first {
                return (winner.result, winner.bestTier)
            }
        }

        // Empty-prose note fallback (Tier 3 Note Title/Sample -> Tier 4 Dataset)
        if let bestLocal = pickBestLocalCode(candidates: fallbackCandidates, sampledText: fallbackSampleText) {
            let validated = MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: bestLocal)
            if validated.code != "UNCLASSIFIED" {
                return (validated, .entireNote)
            }
        }
        if let datasetCode = datasetContext.dominantSchemeCodeByFolder[record.folderPath] ?? datasetContext.corpusDominantSchemeCode {
            let validated = MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: datasetCode)
            if validated.code != "UNCLASSIFIED" {
                return (validated, .entireDataset)
            }
        }
        return (CatalogClassificationResult(scheme: scheme, code: "UNCLASSIFIED", groupHeading: ""), .unresolved)
    }

    // MARK: - Private Lexical & Metadata Helpers

    private static let domainSynonyms: [String: [String]] = [
        "Literature": ["essay", "novel", "poem", "poetry", "literary", "prose", "fiction", "narrative", "author", "manuscript"],
        "Writing": ["essay", "draft", "prose", "writing", "manuscript", "literary", "narrative", "poem", "chapter"],
        "Computing": ["software", "swift", "algorithm", "database", "sqlite", "code", "compiler", "network", "encryption", "computing"],
        "Computer": ["software", "swift", "algorithm", "database", "sqlite", "code", "compiler", "computer", "programming"],
        "Technology": ["engineering", "technology", "software", "swift", "database", "sqlite", "algorithm", "compiler", "hardware", "systems"],
        "Useful": ["engineering", "technology", "software", "swift", "database", "sqlite", "algorithm", "compiler", "applied", "practical"],
        "Engineering": ["engineering", "architecture", "systems", "software", "mechanical", "electrical", "infrastructure", "compiler"],
        "Mathematics": ["theorem", "algebra", "calculus", "matrix", "equation", "proof", "geometry", "statistics"],
        "History": ["archival", "century", "historical", "colonial", "heritage", "chronicle", "empire", "settlement"],
        "Economics": ["market", "inflation", "monetary", "fiscal", "pricing", "trade", "economics", "economy"],
        "Finance": ["portfolio", "budget", "ledger", "accounting", "valuation", "capital", "banking"],
        "Law": ["statute", "legislation", "trademark", "copyright", "contract", "jurisdiction", "regulation", "legal"],
        "Education": ["curriculum", "pedagogy", "classroom", "syllabus", "teaching", "student", "university"],
        "Philosophy": ["ethics", "epistemology", "metaphysics", "logic", "moral", "philosophical"],
        "Psychology": ["cognitive", "behavioural", "perception", "memory", "attention"],
        "Music": ["harmony", "melody", "orchestra", "chord", "sonata", "rhythm", "tempo"]
    ]

    private static func lexicalAffinityScore(code: String, heading: String, loweredText: String) -> Int {
        var score = 0
        let words = heading
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }

        for word in words {
            if loweredText.contains(word.lowercased()) {
                score += 4
            }
            if let expansions = domainSynonyms[word] {
                for term in expansions where loweredText.contains(term) {
                    score += 3
                }
            }
        }
        // Prefer specific sub-divisions (e.g. `PN` over `P`, `820` over `800`) when tied on domain match.
        if score > 0 && code.count >= 2 {
            score += 1
        }
        return score
    }

    private static func pickBestLocalCode(
        candidates: [(code: String, heading: String)],
        sampledText: String
    ) -> String? {
        guard let first = candidates.first else { return nil }
        let topScore = lexicalAffinityScore(
            code: first.code,
            heading: first.heading,
            loweredText: sampledText.lowercased()
        )
        return topScore > 0 ? first.code : nil
    }

    private static func extractHeadings(from body: String) -> [String] {
        var out: [String] = []
        for line in body.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let clean = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty {
                    out.append(clean)
                }
            }
        }
        return out
    }

    private static func extractInlineHashtags(from body: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?:^|\s)#([A-Za-z][A-Za-z0-9_-]{1,32})\b"#) else {
            return []
        }
        let range = NSRange(body.startIndex..<body.endIndex, in: body)
        var seen: Set<String> = []
        var ordered: [String] = []
        for match in regex.matches(in: body, range: range) {
            if match.numberOfRanges >= 2, let tagRange = Range(match.range(at: 1), in: body) {
                let tag = String(body[tagRange]).lowercased()
                if seen.insert(tag).inserted {
                    ordered.append(tag)
                }
            }
        }
        return ordered
    }

    private static func extractFirstSentenceExcerpt(from body: String, fallbackTitle: String) -> String {
        for rawLine in body.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("---") {
                continue
            }
            let maxChars = 160
            if trimmed.count <= maxChars {
                return trimmed
            }
            let idx = trimmed.index(trimmed.startIndex, offsetBy: maxChars)
            return String(trimmed[..<idx]).trimmingCharacters(in: .whitespaces) + "…"
        }
        return fallbackTitle
    }
}
