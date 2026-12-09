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

    /// Classifies a single indexed note and returns a validated `MemoryCatalogRow` (hallucinated codes become `UNCLASSIFIED`).
    public func classifyNote(
        record: IndexedNoteRecord,
        body: String,
        scheme: ClassificationScheme,
        backend: CatalogClassificationBackend = .localOnDeviceOrLexical,
        egressGate: EgressGate? = nil
    ) async throws -> MemoryCatalogRow {
        let sample = Self.sampleNoteForClassification(title: record.title, body: body)
        let candidates = Self.prefilterTop20Candidates(scheme: scheme, sampledText: sample.sampledPromptText)

        let validated: CatalogClassificationResult
        if scheme == .none || candidates.isEmpty {
            validated = CatalogClassificationResult(scheme: scheme, code: "UNCLASSIFIED", groupHeading: "")
        } else {
            switch backend {
            case .localOnDeviceOrLexical:
                let bestLocal = Self.pickBestLocalCode(candidates: candidates, sampledText: sample.sampledPromptText)
                validated = MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: bestLocal)

            case .optInCloudViaEgressGate(let host, let modelID, let responder):
                // Cloud-Private notes must NEVER enter cloud classification; classify locally or leave UNCLASSIFIED without network I/O.
                if record.cloudPrivate {
                    let bestLocal = Self.pickBestLocalCode(candidates: candidates, sampledText: sample.sampledPromptText)
                    validated = MemoryCatalogExporter.validateClassification(scheme: scheme, candidateCode: bestLocal)
                } else {
                    guard let gate = egressGate else {
                        throw EgressError.hostConsentRequired(host: host.lowercased())
                    }
                    let approved = try await gate.prepareCloudEgress(
                        destinationHost: host,
                        modelID: modelID,
                        rawText: sample.sampledPromptText,
                        isCloudPrivateFolder: record.cloudPrivate,
                        estimatedInputTokens: sample.estimatedSampleTokens,
                        maxOutputTokens: 64
                    )
                    let rawCandidateCode = try await responder(approved, candidates)
                    validated = MemoryCatalogExporter.validateClassification(
                        scheme: scheme,
                        candidateCode: rawCandidateCode
                    )
                }
            }
        }

        return MemoryCatalogRow(
            noteID: record.noteID,
            updatedUTC: record.updatedUTC,
            classification: validated,
            tableOfContentsPath: sample.tableOfContentsPath,
            title: record.title,
            tags: sample.extractedTags,
            singleSentenceExcerpt: sample.singleSentenceExcerpt,
            relativePath: record.relativePath,
            referenceCount: record.referenceCount,
            bodySHA256: record.bodySHA256,
            revision: record.revision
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

    /// Classifies all resident indexed notes in the vault and atomically exports optional disposable `AI memories/ai_memories_catalog.csv`.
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
        return (url, rows)
    }

    private func classifyAllVaultNotes(
        vault: VaultActor,
        index: VaultIndexActor,
        scheme: ClassificationScheme,
        backend: CatalogClassificationBackend,
        egressGate: EgressGate?
    ) async throws -> [MemoryCatalogRow] {
        let records = try await index.allIndexedNotes()
        var rows: [MemoryCatalogRow] = []
        rows.reserveCapacity(records.count)

        for record in records {
            if record.relativePath == MemoryCatalogExporter.derivedMarkdownIndexRelativePath {
                continue
            }
            let parsed = try await vault.readNote(relativePath: record.relativePath)
            let row = try await classifyNote(
                record: record,
                body: parsed.body,
                scheme: scheme,
                backend: backend,
                egressGate: egressGate
            )
            rows.append(row)
        }
        return rows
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
