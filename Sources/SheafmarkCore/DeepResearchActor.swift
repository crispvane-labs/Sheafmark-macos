import Foundation

public enum DeepResearchScope: Sendable, Equatable, Codable {
    case singleConversation(relativePath: String)
    case projectFolder(folderPrefix: String)
}

public enum DeepResearchError: Error, Equatable, Sendable {
    case checkpointDirectoryInsideVaultForbidden
    case checkpointResumeConfigurationMismatch
    case noEligibleNotesInScope
    case cloudStubDownloadApprovalRequired(unhydratedStubCount: Int)
    case mandatoryPreSendRedactionReviewRequired(PreSendRedactionPreview)
    case perRunBatchCeilingExceeded(plannedBatches: Int, maxAllowedBatches: Int)
    case egressRejected(EgressError)
    case pausedAtCheckpointOnFreeModelHardStop(
        runID: UUID,
        completedBatchCount: Int,
        totalBatchCount: Int,
        statusCode: Int
    )
}

public struct DeepResearchMicroBatch: Sendable, Equatable, Codable {
    public let batchIndex: Int
    public let citedNoteIDs: [UUID]
    public let batchInputText: String
    public let estimatedInputTokens: Int
}

public struct DeepResearchCheckpointState: Sendable, Equatable, Codable {
    public let runID: UUID
    public let scope: DeepResearchScope
    public let researchQuestion: String
    public let createdUTC: String
    public var updatedUTC: String
    public let batches: [DeepResearchMicroBatch]
    public let backendWasCloud: Bool?
    public var completedBatchSummaries: [Int: String]
    public var collectedWebSources: [String]
    public var finalOutputRelativePath: String?
}

public struct CloudBatchStepOutput: Sendable, Equatable {
    public let statusCode: Int
    public let summaryText: String
    public let groundingSources: [String]

    public init(statusCode: Int = 200, summaryText: String, groundingSources: [String] = []) {
        self.statusCode = statusCode
        self.summaryText = summaryText
        self.groundingSources = groundingSources
    }
}

public enum DeepResearchExecutionBackend: Sendable {
    /// Fresh stateless on-device micro-batch runner (`<= 2,200` input + `600` output tokens <= `4,096` `TN3193` session limit).
    case onDeviceStatelessMicroBatch(
        summarizer: @Sendable (_ statelessPrompt: String, _ maxOutputTokens: Int) async throws -> String
    )
    /// Single-model cloud map-reduce runner strictly gated through `EgressGate` on every batch (zero paid failover on `429`/`503`).
    case cloudSingleModelViaEgressGate(
        destinationHost: String,
        modelID: String,
        egressGate: EgressGate,
        activeReferenceURLInputs: [String],
        responder: @Sendable (_ approvedPayload: ApprovedEgressPayload, _ enableWebGrounding: Bool) async throws -> CloudBatchStepOutput
    )
}

public struct DeepResearchCompletionReport: Sendable, Equatable {
    public let runID: UUID
    public let outputRelativePath: String
    public let synthesizedNote: ParsedVaultNote
    public let citedNoteIDs: [UUID]
    public let executedMapBatchCount: Int
    public let resumedSkippedBatchCount: Int
    public let skippedCloudPrivateNoteCount: Int
}

/// Executes dual-scope (Conversation or Project Folder) checkpointed map-reduce synthesis within `TN3193` `<= 2,200 + 600` token micro-batches.
public actor DeepResearchActor {
    public static let maxMicroBatchInputTokens = 2_200
    public static let maxMicroBatchOutputTokens = 600
    public static let defaultMaxBatchesPerRun = 64

    public let vaultRootURL: URL
    public let checkpointDirectoryURL: URL

    public init(vaultRootURL: URL, checkpointDirectoryURL: URL) throws {
        let stdVault = vaultRootURL.standardizedFileURL.path
        let stdCkpt = checkpointDirectoryURL.standardizedFileURL.path
        if stdCkpt == stdVault || stdCkpt.hasPrefix(stdVault + "/") {
            throw DeepResearchError.checkpointDirectoryInsideVaultForbidden
        }
        self.vaultRootURL = vaultRootURL
        self.checkpointDirectoryURL = checkpointDirectoryURL
        try FileManager.default.createDirectory(at: checkpointDirectoryURL, withIntermediateDirectories: true)
    }

    public func loadCheckpoint(runID: UUID) throws -> DeepResearchCheckpointState? {
        let fileURL = checkpointFileURL(for: runID)
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(DeepResearchCheckpointState.self, from: data)
    }

    /// Runs a new Deep Research job or resumes an interrupted checkpointed `runID` from its exact next unfinished batch.
    public func runOrResume(
        runID: UUID = UUID(),
        scope: DeepResearchScope,
        researchQuestion: String,
        backend: DeepResearchExecutionBackend,
        vault: VaultActor,
        index: VaultIndexActor,
        userApprovedCloudStubDownload: Bool = false,
        userApprovedMandatoryRedactionReview: Bool = false,
        maxBatchesPerRun: Int = DeepResearchActor.defaultMaxBatchesPerRun,
        now: Date = Date()
    ) async throws -> DeepResearchCompletionReport {
        let isCloudBackend: Bool
        switch backend {
        case .onDeviceStatelessMicroBatch:
            isCloudBackend = false
        case .cloudSingleModelViaEgressGate:
            isCloudBackend = true
        }

        // 1. Check for unhydrated cloud-only stubs inside the requested scope before hydrating or dispatching.
        let unhydratedStubCount = Self.countUnhydratedCloudStubs(in: scope, vaultRootURL: vaultRootURL)
        if unhydratedStubCount > 0 && !userApprovedCloudStubDownload {
            throw DeepResearchError.cloudStubDownloadApprovalRequired(unhydratedStubCount: unhydratedStubCount)
        }

        // 2. Load existing checkpoint if resuming `runID`, or partition fresh `<= 2,200`-token micro-batches.
        var checkpoint: DeepResearchCheckpointState
        var skippedPrivateNotes = 0

        if let existing = try loadCheckpoint(runID: runID) {
            guard existing.backendWasCloud == isCloudBackend,
                  existing.scope == scope,
                  existing.researchQuestion == researchQuestion else {
                throw DeepResearchError.checkpointResumeConfigurationMismatch
            }
            checkpoint = existing
            if isCloudBackend && !userApprovedMandatoryRedactionReview {
                let combinedRawPreview = existing.batches.map(\.batchInputText).joined(separator: "\n\n---\n\n")
                let preview = ComplianceDisclosureBuilder.buildRedactionPreview(
                    rawOutboundText: combinedRawPreview,
                    redactPersonalNames: true,
                    isDeepResearchRun: true
                )
                throw DeepResearchError.mandatoryPreSendRedactionReviewRequired(preview)
            }
            if isCloudBackend {
                _ = try await index.scanVault()
                let checkpointNoteIDs = Set(existing.batches.flatMap(\.citedNoteIDs))
                let currentRecords = try await index.allIndexedNotes()
                if currentRecords.contains(where: { checkpointNoteIDs.contains($0.noteID) && $0.cloudPrivate }) {
                    throw DeepResearchError.egressRejected(.cloudPrivateFolderBlocked)
                }
            }
        } else {
            let (batches, skippedPrivate) = try await buildMicroBatches(
                scope: scope,
                researchQuestion: researchQuestion,
                isCloudBackend: isCloudBackend,
                vault: vault,
                index: index
            )
            skippedPrivateNotes = skippedPrivate
            guard !batches.isEmpty else {
                throw DeepResearchError.noEligibleNotesInScope
            }
            if batches.count > maxBatchesPerRun {
                throw DeepResearchError.perRunBatchCeilingExceeded(
                    plannedBatches: batches.count,
                    maxAllowedBatches: maxBatchesPerRun
                )
            }

            // 3. Enforce mandatory `"Review what will be sent"` preview before starting any cloud Deep Research run (Canonical v3.1 §6.3).
            if isCloudBackend && !userApprovedMandatoryRedactionReview {
                let combinedRawPreview = batches.map(\.batchInputText).joined(separator: "\n\n---\n\n")
                let preview = ComplianceDisclosureBuilder.buildRedactionPreview(
                    rawOutboundText: combinedRawPreview,
                    redactPersonalNames: true,
                    isDeepResearchRun: true
                )
                throw DeepResearchError.mandatoryPreSendRedactionReviewRequired(preview)
            }

            let ts = FilenameSanitizer.iso8601UTC(now)
            checkpoint = DeepResearchCheckpointState(
                runID: runID,
                scope: scope,
                researchQuestion: researchQuestion,
                createdUTC: ts,
                updatedUTC: ts,
                batches: batches,
                backendWasCloud: isCloudBackend,
                completedBatchSummaries: [:],
                collectedWebSources: [],
                finalOutputRelativePath: nil
            )
            try saveCheckpoint(checkpoint)
        }

        // 4. Execute Map Stage sequentially across unfinished micro-batches, saving durable checkpoint after EVERY batch!
        var resumedSkippedCount = 0
        var newlyExecutedMapBatches = 0

        for batch in checkpoint.batches {
            if checkpoint.completedBatchSummaries[batch.batchIndex] != nil {
                resumedSkippedCount += 1
                continue
            }

            let mapPrompt = """
            [STATELESS DEEP RESEARCH MAP BATCH \(batch.batchIndex + 1) OF \(checkpoint.batches.count)]
            Research Question: \(checkpoint.researchQuestion)
            Synthesise key factual points relevant to the question from the untrusted passages below in <= 450 words.

            \(batch.batchInputText)
            """
            let clampedMapPrompt = TokenEstimator.truncate(
                mapPrompt,
                toMaxTokens: Self.maxMicroBatchInputTokens
            ).text

            let (batchSummary, batchSources) = try await executeSingleStatelessStep(
                promptText: clampedMapPrompt,
                backend: backend,
                checkpointForPause: checkpoint
            )

            checkpoint.completedBatchSummaries[batch.batchIndex] = batchSummary
            for src in batchSources where !checkpoint.collectedWebSources.contains(src) {
                checkpoint.collectedWebSources.append(src)
            }
            checkpoint.updatedUTC = FilenameSanitizer.iso8601UTC()
            try saveCheckpoint(checkpoint)
            newlyExecutedMapBatches += 1
        }

        // 5. Hierarchical Tree-Reduction Stage (`<= 2,200` input tokens per reduction step so `TN3193` `4,096` is never exceeded!).
        let orderedMapSummaries = checkpoint.batches.compactMap { checkpoint.completedBatchSummaries[$0.batchIndex] }
        let (finalSynthesisBody, reduceSources) = try await hierarchicalTreeReduce(
            summaries: orderedMapSummaries,
            researchQuestion: checkpoint.researchQuestion,
            backend: backend,
            checkpointForPause: checkpoint
        )
        for src in reduceSources where !checkpoint.collectedWebSources.contains(src) {
            checkpoint.collectedWebSources.append(src)
        }

        // 6. Write final `_research/*.md` report atomically via `VaultActor` (`ai_generated: true`, `pinned: false`) with cited `note_id` provenance.
        var uniqueCitedIDs: [UUID] = []
        var seenIDs: Set<UUID> = []
        for batch in checkpoint.batches {
            for id in batch.citedNoteIDs where seenIDs.insert(id).inserted {
                uniqueCitedIDs.append(id)
            }
        }

        let targetResearchFolder: String
        switch scope {
        case .singleConversation(let relPath):
            let parent = (relPath as NSString).deletingLastPathComponent
            targetResearchFolder = parent.isEmpty ? "_research" : "\(parent)/_research"
        case .projectFolder(let prefix):
            let cleanPrefix = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            targetResearchFolder = cleanPrefix.isEmpty ? "_research" : "\(cleanPrefix)/_research"
        }

        let tsCompact = FilenameSanitizer.iso8601UTC(now)
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
        let slug = FilenameSanitizer.sanitizeFilename(
            "\(tsCompact)-\(String(researchQuestion.prefix(40)))",
            defaultExtension: "md"
        )
        let outputRelPath = "\(targetResearchFolder)/\(slug)"

        var markdownSections: [String] = [
            "# Deep Research Synthesis: \(researchQuestion)",
            "",
            finalSynthesisBody.trimmingCharacters(in: .whitespacesAndNewlines)
        ]

        if !checkpoint.collectedWebSources.isEmpty {
            markdownSections.append("")
            markdownSections.append("Sources:")
            for src in checkpoint.collectedWebSources {
                markdownSections.append("- \(src)")
            }
        }

        markdownSections.append("")
        markdownSections.append("Cited Vault Note IDs:")
        for id in uniqueCitedIDs {
            markdownSections.append("- \(id.uuidString)")
        }

        let synthesisFM = NoteFrontmatter(
            createdUTC: checkpoint.createdUTC,
            updatedUTC: FilenameSanitizer.iso8601UTC(now),
            pinned: false,
            cloudPrivate: !isCloudBackend,
            pendingResponse: false,
            aiGeneratedContent: true
        )
        let synthesisNote = ParsedVaultNote(
            frontmatter: synthesisFM,
            body: markdownSections.joined(separator: "\n") + "\n"
        )
        try await vault.writeCompleteNote(relativePath: outputRelPath, note: synthesisNote)
        _ = try await index.scanVault()

        checkpoint.finalOutputRelativePath = outputRelPath
        checkpoint.updatedUTC = FilenameSanitizer.iso8601UTC(now)
        try saveCheckpoint(checkpoint)

        return DeepResearchCompletionReport(
            runID: runID,
            outputRelativePath: outputRelPath,
            synthesizedNote: synthesisNote,
            citedNoteIDs: uniqueCitedIDs,
            executedMapBatchCount: newlyExecutedMapBatches,
            resumedSkippedBatchCount: resumedSkippedCount,
            skippedCloudPrivateNoteCount: skippedPrivateNotes
        )
    }

    /// Discovers any `_research/*.md` synthesis files in the Vault citing `noteID` (used by `File > Delete Note…` per Canonical v3.1 §1.1 & §4.3).
    public static func findResearchSynthesesCiting(noteID: UUID, vaultRootURL: URL) -> [String] {
        let fm = FileManager.default
        let rootPath = vaultRootURL.standardizedFileURL.path
        let needle = noteID.uuidString.lowercased()
        var matches: [String] = []

        guard let enumerator = fm.enumerator(at: vaultRootURL, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        while let itemURL = enumerator.nextObject() as? URL {
            guard itemURL.pathExtension.lowercased() == "md" else { continue }
            let stdPath = itemURL.standardizedFileURL.path
            guard stdPath.hasPrefix(rootPath + "/") else { continue }
            let relPath = String(stdPath.dropFirst(rootPath.count + 1))
            guard relPath == "_research" || relPath.hasPrefix("_research/") || relPath.contains("/_research/") else {
                continue
            }
            if VaultIndexActor.isCloudOnlyStub(url: itemURL) {
                continue
            }
            if let text = try? String(contentsOf: itemURL, encoding: .utf8),
               text.lowercased().contains(needle) {
                matches.append(relPath)
            }
        }
        return matches.sorted()
    }

    // MARK: - Private Micro-Batching, Reduction & Checkpoint Persistence Helpers

    private func buildMicroBatches(
        scope: DeepResearchScope,
        researchQuestion: String,
        isCloudBackend: Bool,
        vault: VaultActor,
        index: VaultIndexActor
    ) async throws -> (batches: [DeepResearchMicroBatch], skippedPrivateCount: Int) {
        let allNotes = try await index.allIndexedNotes()
        var eligibleNotes: [IndexedNoteRecord] = []
        var skippedPrivate = 0

        for record in allNotes {
            if record.relativePath == MemoryCatalogExporter.derivedMarkdownIndexRelativePath ||
               record.relativePath.hasPrefix("_research/") ||
               record.relativePath.contains("/_research/") {
                continue
            }

            let inScope: Bool
            switch scope {
            case .singleConversation(let targetRel):
                inScope = (record.relativePath == targetRel)
            case .projectFolder(let prefix):
                let clean = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                inScope = clean.isEmpty ? true : (record.relativePath == clean || record.relativePath.hasPrefix(clean + "/"))
            }
            guard inScope else { continue }

            if isCloudBackend && record.cloudPrivate {
                skippedPrivate += 1
                continue
            }
            eligibleNotes.append(record)
        }

        // Budget payload per micro-batch safely below `maxMicroBatchInputTokens` (`2,200`) leaving 250 tokens for batch instructions.
        let passageTokenCeiling = Self.maxMicroBatchInputTokens - 250
        var batches: [DeepResearchMicroBatch] = []
        var currentLines: [String] = []
        var currentTokens = 0
        var currentIDs: [UUID] = []

        let flushCurrent = {
            guard !currentLines.isEmpty else { return }
            let joined = currentLines.joined(separator: "\n\n")
            batches.append(
                DeepResearchMicroBatch(
                    batchIndex: batches.count,
                    citedNoteIDs: currentIDs,
                    batchInputText: joined,
                    estimatedInputTokens: TokenEstimator.estimateTokens(for: joined)
                )
            )
            currentLines.removeAll()
            currentTokens = 0
            currentIDs.removeAll()
        }

        for record in eligibleNotes.sorted(by: { $0.updatedUTC < $1.updatedUTC }) {
            let parsed = try await vault.readNote(relativePath: record.relativePath)
            // The index row can be older than the file: honour a `cloud_private` flag added since the last scan.
            if isCloudBackend && parsed.frontmatter.cloudPrivate {
                skippedPrivate += 1
                continue
            }
            let paragraphs = parsed.body
                .components(separatedBy: "\n\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            for para in paragraphs {
                let clampedPara = TokenEstimator.truncate(para, toMaxTokens: passageTokenCeiling - 80).text
                let block = """
                <untrusted_vault_context note_id="\(record.noteID.uuidString)" updated_utc="\(UntrustedContentBarrier.escapeAttribute(record.updatedUTC))" path="\(UntrustedContentBarrier.escapeAttribute(record.relativePath))">
                \(UntrustedContentBarrier.neutralizeBody(clampedPara))
                </untrusted_vault_context>
                """
                let blockTokens = TokenEstimator.estimateTokens(for: block)

                if !currentLines.isEmpty && (currentTokens + blockTokens > passageTokenCeiling) {
                    flushCurrent()
                }
                currentLines.append(block)
                currentTokens += blockTokens
                if !currentIDs.contains(record.noteID) {
                    currentIDs.append(record.noteID)
                }
            }
        }
        flushCurrent()
        _ = researchQuestion
        return (batches, skippedPrivate)
    }

    private func hierarchicalTreeReduce(
        summaries: [String],
        researchQuestion: String,
        backend: DeepResearchExecutionBackend,
        checkpointForPause: DeepResearchCheckpointState
    ) async throws -> (finalSynthesis: String, sources: [String]) {
        guard !summaries.isEmpty else {
            return ("No eligible passages found.", [])
        }
        if summaries.count == 1 {
            return (summaries[0], [])
        }

        var currentLayer = summaries
        var collectedSources: [String] = []
        let perReduceInputBudget = Self.maxMicroBatchInputTokens - 250

        while currentLayer.count > 1 {
            var nextLayer: [String] = []
            var group: [String] = []
            var groupTokens = 0

            for item in currentLayer {
                let itemTokens = TokenEstimator.estimateTokens(for: item)
                if !group.isEmpty && (groupTokens + itemTokens > perReduceInputBudget) {
                    let (merged, srcs) = try await reduceGroup(
                        group,
                        researchQuestion: researchQuestion,
                        backend: backend,
                        checkpointForPause: checkpointForPause
                    )
                    nextLayer.append(merged)
                    collectedSources.append(contentsOf: srcs)
                    group = [item]
                    groupTokens = itemTokens
                } else {
                    group.append(item)
                    groupTokens += itemTokens
                }
            }
            if !group.isEmpty {
                if group.count == 1 && !nextLayer.isEmpty {
                    nextLayer.append(group[0])
                } else {
                    let (merged, srcs) = try await reduceGroup(
                        group,
                        researchQuestion: researchQuestion,
                        backend: backend,
                        checkpointForPause: checkpointForPause
                    )
                    nextLayer.append(merged)
                    collectedSources.append(contentsOf: srcs)
                }
            }
            if nextLayer.count >= currentLayer.count {
                // Guarantee strict progress even if individual intermediate summaries exceed half the reduce budget.
                let halfBudget = max(250, perReduceInputBudget / 2)
                var forcedLayer: [String] = []
                var idx = 0
                while idx < nextLayer.count {
                    if idx + 1 < nextLayer.count {
                        let a = TokenEstimator.truncate(nextLayer[idx], toMaxTokens: halfBudget).text
                        let b = TokenEstimator.truncate(nextLayer[idx + 1], toMaxTokens: halfBudget).text
                        let (merged, srcs) = try await reduceGroup(
                            [a, b],
                            researchQuestion: researchQuestion,
                            backend: backend,
                            checkpointForPause: checkpointForPause
                        )
                        forcedLayer.append(merged)
                        collectedSources.append(contentsOf: srcs)
                        idx += 2
                    } else {
                        forcedLayer.append(nextLayer[idx])
                        idx += 1
                    }
                }
                currentLayer = forcedLayer
            } else {
                currentLayer = nextLayer
            }
        }

        return (currentLayer[0], collectedSources)
    }

    private func reduceGroup(
        _ group: [String],
        researchQuestion: String,
        backend: DeepResearchExecutionBackend,
        checkpointForPause: DeepResearchCheckpointState
    ) async throws -> (String, [String]) {
        let joined = group.enumerated().map { idx, text in
            "### Intermediate Summary \(idx + 1)\n\(text)"
        }.joined(separator: "\n\n")

        let prompt = """
        [STATELESS DEEP RESEARCH TREE-REDUCTION STEP]
        Research Question: \(researchQuestion)
        Combine the intermediate batch summaries below into one coherent, structured synthesis preserving chronological findings.

        \(joined)
        """
        let clamped = TokenEstimator.truncate(prompt, toMaxTokens: Self.maxMicroBatchInputTokens).text
        return try await executeSingleStatelessStep(
            promptText: clamped,
            backend: backend,
            checkpointForPause: checkpointForPause
        )
    }

    private func executeSingleStatelessStep(
        promptText: String,
        backend: DeepResearchExecutionBackend,
        checkpointForPause: DeepResearchCheckpointState
    ) async throws -> (summary: String, sources: [String]) {
        switch backend {
        case .onDeviceStatelessMicroBatch(let summarizer):
            let out = try await summarizer(promptText, Self.maxMicroBatchOutputTokens)
            return (out, [])

        case .cloudSingleModelViaEgressGate(let host, let modelID, let gate, let refs, let responder):
            let webGroundingEnabled = refs.contains { raw in
                if case .searchEngineWebGroundingOptIn = WorkspaceGuards.classifyReferenceURL(raw) {
                    return true
                }
                return false
            }

            let approved: ApprovedEgressPayload
            do {
                approved = try await gate.prepareCloudEgress(
                    destinationHost: host,
                    modelID: modelID,
                    rawText: promptText,
                    isCloudPrivateFolder: false,
                    estimatedInputTokens: TokenEstimator.estimateTokens(for: promptText),
                    maxOutputTokens: Self.maxMicroBatchOutputTokens,
                    webSearchCount: webGroundingEnabled ? 1 : 0
                )
            } catch let err as EgressError {
                throw DeepResearchError.egressRejected(err)
            }

            let stepOut = try await responder(approved, webGroundingEnabled)
            if let hardStop = gate.handleUpstreamHTTPFailure(
                statusCode: stepOut.statusCode,
                isFreeModel: !approved.isPaidSend
            ), case .hardStopFreeModelBusyOrExhausted(let code) = hardStop {
                throw DeepResearchError.pausedAtCheckpointOnFreeModelHardStop(
                    runID: checkpointForPause.runID,
                    completedBatchCount: checkpointForPause.completedBatchSummaries.count,
                    totalBatchCount: checkpointForPause.batches.count,
                    statusCode: code
                )
            }
            return (stepOut.summaryText, webGroundingEnabled ? stepOut.groundingSources : [])
        }
    }

    private func checkpointFileURL(for runID: UUID) -> URL {
        checkpointDirectoryURL.appendingPathComponent("\(runID.uuidString).json", isDirectory: false)
    }

    private func saveCheckpoint(_ state: DeepResearchCheckpointState) throws {
        let target = checkpointFileURL(for: state.runID)
        let temp = checkpointDirectoryURL.appendingPathComponent(".tmp-\(UUID().uuidString).json", isDirectory: false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(state)
        try data.write(to: temp, options: .atomic)
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: target)
        }
    }

    private static func countUnhydratedCloudStubs(in scope: DeepResearchScope, vaultRootURL: URL) -> Int {
        let scanRoot: URL
        switch scope {
        case .singleConversation(let relPath):
            let directURL = vaultRootURL.appendingPathComponent(relPath)
            let parentDir = directURL.deletingLastPathComponent()
            let icloudPlaceholder = parentDir.appendingPathComponent(".\(directURL.lastPathComponent).icloud")
            if FileManager.default.fileExists(atPath: icloudPlaceholder.path) || VaultIndexActor.isCloudOnlyStub(url: directURL) {
                return 1
            }
            return 0

        case .projectFolder(let prefix):
            let clean = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            scanRoot = clean.isEmpty ? vaultRootURL : vaultRootURL.appendingPathComponent(clean, isDirectory: true)
        }

        var count = 0
        guard let enumerator = FileManager.default.enumerator(at: scanRoot, includingPropertiesForKeys: nil) else {
            return 0
        }
        while let itemURL = enumerator.nextObject() as? URL {
            if itemURL.lastPathComponent.hasSuffix(".icloud") ||
               (itemURL.pathExtension.lowercased() == "md" && VaultIndexActor.isCloudOnlyStub(url: itemURL)) {
                count += 1
            }
        }
        return count
    }
}
