import Foundation
import Compression
import CryptoKit

public enum ExternalHistoryProvider: String, Sendable, Equatable {
    case chatGPT = "ChatGPT"
    case claude = "Claude"
    case geminiTakeout = "GeminiTakeout"
}

public enum ArchiveImportError: Error, Equatable, Sendable {
    case archiveExceedsMaxBytes(actualBytes: Int64, maxBytes: Int64)
    case archiveExceedsMaxEntries(actualEntries: Int, maxEntries: Int)
    case unsafeArchiveEntryPath(entryPath: String, reason: String)
    case symlinkEntryForbidden(entryPath: String)
    case uncompressedBudgetOrRatioExceeded(entryPath: String)
    case unsupportedOrCorruptZipArchive(reason: String)
    case unrecognizedExportSchema
}

public struct ImportedConversationTurn: Sendable, Equatable {
    public let roleLabel: String
    public let timestampUTC: String
    public let text: String

    public init(roleLabel: String, timestampUTC: String, text: String) {
        self.roleLabel = roleLabel
        self.timestampUTC = timestampUTC
        self.text = text
    }
}

public struct ParsedImportedConversation: Sendable, Equatable {
    public let provider: ExternalHistoryProvider
    public let externalID: String
    public let title: String
    public let createdUTC: String
    public let updatedUTC: String
    public let turns: [ImportedConversationTurn]
}

public struct ArchiveImportReport: Sendable, Equatable {
    public let createdNotePaths: [String]
    public let updatedUneditedNotePaths: [String]
    public let preservedUserEditedSidecarPaths: [String]
    public let skippedUnchangedCount: Int
    public let skippedMalformedRecordCount: Int
}

/// Imports ChatGPT, Claude, and best-effort Gemini Takeout exports in-process (zero subprocesses) with Zip-Slip & edit-preservation guards.
public actor ArchiveImporterActor {
    public static let defaultMaxArchiveBytes: Int64 = 2 * 1_024 * 1_024 * 1_024 // 2 GB
    public static let defaultMaxArchiveEntries: Int = 10_000
    public static let defaultMaxTotalUncompressedBytes: Int = 256 * 1_024 * 1_024 // 256 MB uncompressed text cap
    public static let defaultMaxCompressionRatio: Int = 100

    private static let baselineMarkerPrefix = "<!-- sheafmark_import_baseline_sha256: "
    private static let baselineMarkerSuffix = " -->"

    public init() {}

    // MARK: - High-Level Import Entry Points (`.zip` File or Standalone `.json`/`.html` File)

    public func importArchiveOrFile(
        at sourceURL: URL,
        providerHint: ExternalHistoryProvider? = nil,
        vault: VaultActor,
        index: VaultIndexActor? = nil,
        maxArchiveBytes: Int64 = ArchiveImporterActor.defaultMaxArchiveBytes,
        maxArchiveEntries: Int = ArchiveImporterActor.defaultMaxArchiveEntries,
        maxTotalUncompressedBytes: Int = ArchiveImporterActor.defaultMaxTotalUncompressedBytes
    ) async throws -> ArchiveImportReport {
        // Reject top-level symlinks immediately.
        if let vals = try? sourceURL.resourceValues(forKeys: [.isSymbolicLinkKey]),
           vals.isSymbolicLink == true {
            throw ArchiveImportError.symlinkEntryForbidden(entryPath: sourceURL.lastPathComponent)
        }

        let attr = try FileManager.default.attributesOfItem(atPath: sourceURL.path)
        let fileSize = (attr[.size] as? NSNumber)?.int64Value ?? 0
        if fileSize > maxArchiveBytes {
            throw ArchiveImportError.archiveExceedsMaxBytes(actualBytes: fileSize, maxBytes: maxArchiveBytes)
        }

        let ext = sourceURL.pathExtension.lowercased()
        var extractedFiles: [(path: String, data: Data)] = []

        if ext == "zip" {
            let zipData = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
            extractedFiles = try Self.extractSafeTextEntriesFromZip(
                zipData: zipData,
                maxArchiveBytes: maxArchiveBytes,
                maxEntries: maxArchiveEntries,
                maxTotalUncompressedBytes: maxTotalUncompressedBytes
            )
        } else {
            let rawData = try Data(contentsOf: sourceURL)
            if rawData.count > maxTotalUncompressedBytes {
                throw ArchiveImportError.uncompressedBudgetOrRatioExceeded(entryPath: sourceURL.lastPathComponent)
            }
            extractedFiles = [(sourceURL.lastPathComponent, rawData)]
        }

        var allConversations: [ParsedImportedConversation] = []
        var totalMalformedSkipped = 0

        for file in extractedFiles {
            let lowerName = (file.path as NSString).lastPathComponent.lowercased()
            if lowerName.hasSuffix(".json") {
                let (parsed, skipped) = try Self.parseJSONExportPayload(
                    data: file.data,
                    entryPath: file.path,
                    providerHint: providerHint
                )
                allConversations.append(contentsOf: parsed)
                totalMalformedSkipped += skipped
            } else if lowerName.hasSuffix(".html") || lowerName.hasSuffix(".htm") {
                if providerHint == nil || providerHint == .geminiTakeout {
                    let (parsed, skipped) = Self.parseBestEffortGeminiTakeoutHTML(
                        data: file.data,
                        entryPath: file.path
                    )
                    allConversations.append(contentsOf: parsed)
                    totalMalformedSkipped += skipped
                }
            }
        }

        return try await persistImportedConversations(
            allConversations,
            skippedMalformedRecordCount: totalMalformedSkipped,
            vault: vault,
            index: index
        )
    }

    // MARK: - Persistence with `pinned: false` Untrusted Isolation & Post-Import User-Edit Preservation

    public func persistImportedConversations(
        _ conversations: [ParsedImportedConversation],
        skippedMalformedRecordCount: Int = 0,
        vault: VaultActor,
        index: VaultIndexActor? = nil
    ) async throws -> ArchiveImportReport {
        var createdPaths: [String] = []
        var updatedPaths: [String] = []
        var sidecarPaths: [String] = []
        var unchangedCount = 0

        for conv in conversations {
            let folderRel = "Imported/\(conv.provider.rawValue)"
            let stableSlug = FilenameSanitizer.sanitizeFilename(
                "\(conv.title)-\(String(conv.externalID.prefix(8)))",
                defaultExtension: "md"
            )
            let primaryRelPath = "\(folderRel)/\(stableSlug)"

            let renderedCleanBody = Self.renderUntrustedImportedMarkdownBody(for: conv)
            let incomingBodySHA = Self.sha256Hex(renderedCleanBody)
            let bodyWithBaselineMarker = "\(Self.baselineMarkerPrefix)\(incomingBodySHA)\(Self.baselineMarkerSuffix)\n\n\(renderedCleanBody)"

            if try await vault.noteExists(relativePath: primaryRelPath) {
                let existingOnDisk = try await vault.readNote(relativePath: primaryRelPath)
                let (recordedBaselineSHA, currentCleanBody) = Self.splitBaselineMarker(from: existingOnDisk.body)
                let currentCleanSHA = Self.sha256Hex(currentCleanBody)

                if currentCleanSHA == incomingBodySHA {
                    unchangedCount += 1
                    continue
                }

                if let baseline = recordedBaselineSHA, baseline == currentCleanSHA {
                    // User has NOT edited the imported note since last import -> safe to update in place (keeping `note_id` & `pinned: false`).
                    var refreshedFM = existingOnDisk.frontmatter
                    refreshedFM.updatedUTC = conv.updatedUTC
                    refreshedFM.revision = FilenameSanitizer.generateULID()
                    refreshedFM.pinned = false
                    refreshedFM.aiGeneratedContent = true
                    let updatedNote = ParsedVaultNote(frontmatter: refreshedFM, body: bodyWithBaselineMarker)
                    try await vault.writeCompleteNote(relativePath: primaryRelPath, note: updatedNote)
                    updatedPaths.append(primaryRelPath)
                } else {
                    // User edited `<name>.md` after importing -> NEVER overwrite their edits; write `<stem> (import update).md`!
                    let stemWithoutMD = primaryRelPath.hasSuffix(".md")
                        ? String((stableSlug as NSString).deletingPathExtension)
                        : stableSlug
                    let updateFilename = FilenameSanitizer.sanitizeFilename(
                        "\(stemWithoutMD) (import update)",
                        defaultExtension: "md"
                    )
                    let updateRelPath = "\(folderRel)/\(updateFilename)"
                    let sidecarFM = NoteFrontmatter(
                        createdUTC: conv.createdUTC,
                        updatedUTC: conv.updatedUTC,
                        pinned: false,
                        cloudPrivate: existingOnDisk.frontmatter.cloudPrivate,
                        pendingResponse: false,
                        aiGeneratedContent: true
                    )
                    let sidecarNote = ParsedVaultNote(frontmatter: sidecarFM, body: bodyWithBaselineMarker)
                    try await vault.writeCompleteNote(relativePath: updateRelPath, note: sidecarNote)
                    sidecarPaths.append(updateRelPath)
                }
            } else {
                // Brand-new import: always `pinned: false` so untrusted archives can never inject global Custom Instructions!
                let freshFM = NoteFrontmatter(
                    createdUTC: conv.createdUTC,
                    updatedUTC: conv.updatedUTC,
                    pinned: false,
                    cloudPrivate: false,
                    pendingResponse: false,
                    aiGeneratedContent: true
                )
                let freshNote = ParsedVaultNote(frontmatter: freshFM, body: bodyWithBaselineMarker)
                try await vault.writeCompleteNote(relativePath: primaryRelPath, note: freshNote)
                createdPaths.append(primaryRelPath)
            }
        }

        if let index {
            _ = try await index.scanVault()
        }

        return ArchiveImportReport(
            createdNotePaths: createdPaths,
            updatedUneditedNotePaths: updatedPaths,
            preservedUserEditedSidecarPaths: sidecarPaths,
            skippedUnchangedCount: unchangedCount,
            skippedMalformedRecordCount: skippedMalformedRecordCount
        )
    }

    // MARK: - Sandbox-Native Pure-Swift ZIP Central Directory Reader & Zip-Slip / Symlink / Bomb Guard

    /// Validates an archive entry path against Zip-Slip (`..`, leading `/`, `\`, null bytes, Windows drive colons).
    public static func validateSafeArchiveEntryPath(_ entryPath: String) -> String? {
        if entryPath.isEmpty {
            return "Empty archive entry path."
        }
        if entryPath.contains("\0") {
            return "Null byte in archive entry path."
        }
        if entryPath.hasPrefix("/") || entryPath.hasPrefix("\\") || entryPath.contains("\\") {
            return "Absolute or backslash path traversal is forbidden."
        }
        if entryPath.contains(":") {
            return "Drive-letter or scheme colon in archive entry path is forbidden."
        }
        let parts = entryPath.split(separator: "/", omittingEmptySubsequences: false)
        for seg in parts {
            if seg == ".." || seg == "." {
                return "Parent-directory ('..') or dot traversal segment is forbidden."
            }
        }
        return nil
    }

    public static func extractSafeTextEntriesFromZip(
        zipData: Data,
        maxArchiveBytes: Int64 = defaultMaxArchiveBytes,
        maxEntries: Int = defaultMaxArchiveEntries,
        maxTotalUncompressedBytes: Int = defaultMaxTotalUncompressedBytes,
        maxCompressionRatio: Int = defaultMaxCompressionRatio
    ) throws -> [(path: String, data: Data)] {
        if Int64(zipData.count) > maxArchiveBytes {
            throw ArchiveImportError.archiveExceedsMaxBytes(actualBytes: Int64(zipData.count), maxBytes: maxArchiveBytes)
        }
        guard zipData.count >= 22 else {
            throw ArchiveImportError.unsupportedOrCorruptZipArchive(reason: "File too small to be a valid ZIP archive.")
        }

        // Locate End of Central Directory (EOCD) signature `0x06054b50` scanning backwards up to max 64 KB comment window.
        let minEOCDOffset = max(0, zipData.count - 65_557)
        var eocdOffset: Int?
        for offset in stride(from: zipData.count - 22, through: minEOCDOffset, by: -1) {
            if readUInt32LE(zipData, at: offset) == 0x0605_4B50 {
                eocdOffset = offset
                break
            }
        }
        guard let eocd = eocdOffset else {
            throw ArchiveImportError.unsupportedOrCorruptZipArchive(reason: "Missing ZIP End of Central Directory signature.")
        }

        let totalEntries = Int(readUInt16LE(zipData, at: eocd + 10))
        if totalEntries > maxEntries {
            throw ArchiveImportError.archiveExceedsMaxEntries(actualEntries: totalEntries, maxEntries: maxEntries)
        }

        let centralDirSize = Int(readUInt32LE(zipData, at: eocd + 12))
        let centralDirOffset = Int(readUInt32LE(zipData, at: eocd + 16))
        guard centralDirOffset >= 0,
              centralDirSize >= 0,
              centralDirOffset + centralDirSize <= zipData.count else {
            throw ArchiveImportError.unsupportedOrCorruptZipArchive(reason: "Invalid ZIP Central Directory bounds.")
        }

        var cursor = centralDirOffset
        let centralDirEnd = centralDirOffset + centralDirSize
        var runningUncompressedBytes = 0
        var results: [(path: String, data: Data)] = []

        for _ in 0..<totalEntries {
            guard cursor + 46 <= centralDirEnd,
                  readUInt32LE(zipData, at: cursor) == 0x0201_4B50 else {
                throw ArchiveImportError.unsupportedOrCorruptZipArchive(reason: "Corrupt Central Directory file header.")
            }

            let compressionMethod = readUInt16LE(zipData, at: cursor + 10)
            let compressedSize = Int(readUInt32LE(zipData, at: cursor + 20))
            let uncompressedSize = Int(readUInt32LE(zipData, at: cursor + 24))
            let fileNameLen = Int(readUInt16LE(zipData, at: cursor + 28))
            let extraLen = Int(readUInt16LE(zipData, at: cursor + 30))
            let commentLen = Int(readUInt16LE(zipData, at: cursor + 32))
            let externalAttrs = readUInt32LE(zipData, at: cursor + 38)
            let localHeaderOffset = Int(readUInt32LE(zipData, at: cursor + 42))

            let nameStart = cursor + 46
            let nameEnd = nameStart + fileNameLen
            guard nameEnd + extraLen + commentLen <= centralDirEnd else {
                throw ArchiveImportError.unsupportedOrCorruptZipArchive(reason: "Truncated Central Directory entry metadata.")
            }

            let entryPath = String(decoding: zipData[nameStart..<nameEnd], as: UTF8.self)
            cursor = nameEnd + extraLen + commentLen

            // Reject directory entries only after validating path safety!
            let trimmedForValidation = entryPath.hasSuffix("/") ? String(entryPath.dropLast()) : entryPath
            if !trimmedForValidation.isEmpty, let unsafeReason = validateSafeArchiveEntryPath(trimmedForValidation) {
                throw ArchiveImportError.unsafeArchiveEntryPath(entryPath: entryPath, reason: unsafeReason)
            }

            // Check Unix mode bits in upper 16 bits of external attributes for `S_IFLNK` (`0o120000`).
            let unixFileType = (externalAttrs >> 16) & 0o170000
            if unixFileType == 0o120000 {
                throw ArchiveImportError.symlinkEntryForbidden(entryPath: entryPath)
            }

            if entryPath.hasSuffix("/") {
                continue
            }

            // Enforce zip-bomb expansion ratio and total uncompressed byte budget on ALL entries before decompressing.
            if uncompressedSize < 0 || compressedSize < 0 {
                throw ArchiveImportError.uncompressedBudgetOrRatioExceeded(entryPath: entryPath)
            }
            if compressedSize > 0 && uncompressedSize > 1_024 * 1_024 && (uncompressedSize / max(1, compressedSize)) > maxCompressionRatio {
                throw ArchiveImportError.uncompressedBudgetOrRatioExceeded(entryPath: entryPath)
            }
            if compressedSize == 0 && uncompressedSize > 0 {
                throw ArchiveImportError.uncompressedBudgetOrRatioExceeded(entryPath: entryPath)
            }
            if runningUncompressedBytes + uncompressedSize > maxTotalUncompressedBytes {
                throw ArchiveImportError.uncompressedBudgetOrRatioExceeded(entryPath: entryPath)
            }
            runningUncompressedBytes += uncompressedSize

            // Only materialize `.json` / `.html` / `.htm` conversation files (skipping bundled media/images safely).
            let lowerPath = entryPath.lowercased()
            guard lowerPath.hasSuffix(".json") || lowerPath.hasSuffix(".html") || lowerPath.hasSuffix(".htm") else {
                continue
            }

            guard localHeaderOffset >= 0,
                  localHeaderOffset + 30 <= zipData.count,
                  readUInt32LE(zipData, at: localHeaderOffset) == 0x0403_4B50 else {
                throw ArchiveImportError.unsupportedOrCorruptZipArchive(reason: "Missing Local File Header for \(entryPath).")
            }

            let localNameLen = Int(readUInt16LE(zipData, at: localHeaderOffset + 26))
            let localExtraLen = Int(readUInt16LE(zipData, at: localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compressedSize
            guard dataStart >= 0, dataEnd <= zipData.count else {
                throw ArchiveImportError.unsupportedOrCorruptZipArchive(reason: "Truncated Local File payload for \(entryPath).")
            }

            let payloadSlice = Data(zipData[dataStart..<dataEnd])
            let decodedData: Data
            if compressionMethod == 0 {
                guard payloadSlice.count == uncompressedSize else {
                    throw ArchiveImportError.uncompressedBudgetOrRatioExceeded(entryPath: entryPath)
                }
                decodedData = payloadSlice
            } else if compressionMethod == 8 {
                decodedData = try inflateDeflateStream(
                    payloadSlice,
                    expectedUncompressedBytes: uncompressedSize,
                    maxAllowedBytes: maxTotalUncompressedBytes,
                    entryPath: entryPath
                )
            } else {
                throw ArchiveImportError.unsupportedOrCorruptZipArchive(
                    reason: "Unsupported ZIP compression method \(compressionMethod) on \(entryPath)."
                )
            }

            results.append((entryPath, decodedData))
        }

        return results
    }

    private static func inflateDeflateStream(
        _ compressed: Data,
        expectedUncompressedBytes: Int,
        maxAllowedBytes: Int,
        entryPath: String
    ) throws -> Data {
        if expectedUncompressedBytes == 0 {
            return Data()
        }
        let targetCap = min(maxAllowedBytes, max(expectedUncompressedBytes + 64, 1_024))

        // Strip optional 2-byte RFC 1950 zlib header if present so `COMPRESSION_ZLIB` (raw RFC 1951 Deflate) handles both cleanly.
        var inputSlice = compressed
        if compressed.count >= 6 {
            let b0 = Int(compressed[compressed.startIndex])
            let b1 = Int(compressed[compressed.index(after: compressed.startIndex)])
            if (b0 & 0x0F) == 8 && ((b0 << 8) + b1) % 31 == 0 {
                // Try raw Deflate first; only fall back to stripping 2-byte header if raw fails.
                if let rawDecoded = runLibCompressionZlib(compressed, destinationCapacity: targetCap),
                   rawDecoded.count == expectedUncompressedBytes {
                    return rawDecoded
                }
                inputSlice = Data(compressed.dropFirst(2))
            }
        }

        guard let decoded = runLibCompressionZlib(inputSlice, destinationCapacity: targetCap) else {
            throw ArchiveImportError.unsupportedOrCorruptZipArchive(reason: "Deflate decompression failed for \(entryPath).")
        }
        if decoded.count > maxAllowedBytes || decoded.count != expectedUncompressedBytes {
            throw ArchiveImportError.uncompressedBudgetOrRatioExceeded(entryPath: entryPath)
        }
        return decoded
    }

    private static func runLibCompressionZlib(_ srcData: Data, destinationCapacity: Int) -> Data? {
        var dst = Data(count: destinationCapacity)
        let written: Int = srcData.withUnsafeBytes { srcRaw in
            guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return dst.withUnsafeMutableBytes { dstRaw in
                guard let dstBase = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase,
                    destinationCapacity,
                    srcBase,
                    srcData.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard written > 0 else { return nil }
        dst.count = written
        return dst
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let b0 = UInt16(data[offset])
        let b1 = UInt16(data[offset + 1]) << 8
        return b0 | b1
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    // MARK: - Provider JSON & Best-Effort Gemini Takeout Parsers

    public static func parseJSONExportPayload(
        data: Data,
        entryPath: String,
        providerHint: ExternalHistoryProvider? = nil
    ) throws -> (conversations: [ParsedImportedConversation], skippedMalformedCount: Int) {
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            return ([], 1)
        }
        guard let array = json as? [[String: Any]] else {
            return ([], 0)
        }

        var out: [ParsedImportedConversation] = []
        var skipped = 0

        for record in array {
            // 1. ChatGPT `conversations.json` schema (`mapping` + `current_node` DAG).
            if record["mapping"] is [String: Any] && (providerHint == nil || providerHint == .chatGPT) {
                if let parsed = parseChatGPTRecord(record) {
                    out.append(parsed)
                } else {
                    skipped += 1
                }
                continue
            }

            // 2. Claude `conversations.json` schema (`chat_messages` + `uuid`).
            if record["chat_messages"] is [[String: Any]] && (providerHint == nil || providerHint == .claude) {
                if let parsed = parseClaudeRecord(record) {
                    out.append(parsed)
                } else {
                    skipped += 1
                }
                continue
            }

            // 3. Best-effort Google Takeout Gemini MyActivity JSON schema (`header` / `title` / `time` / `safeHtmlItem`).
            if (record["header"] != nil || record["safeHtmlItem"] != nil || record["subtitles"] != nil) &&
               (providerHint == nil || providerHint == .geminiTakeout) {
                if let parsed = parseGeminiTakeoutActivityRecord(record) {
                    out.append(parsed)
                } else {
                    skipped += 1
                }
                continue
            }

            skipped += 1
        }

        return (out, skipped)
    }

    /// Walks ChatGPT's `mapping` DAG backwards from `current_node` so only the active conversation branch is imported.
    private static func parseChatGPTRecord(_ record: [String: Any]) -> ParsedImportedConversation? {
        guard let mapping = record["mapping"] as? [String: [String: Any]] else { return nil }
        let title = ((record["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "Imported ChatGPT Conversation"
        let id = (record["id"] as? String) ?? (record["conversation_id"] as? String) ?? sha256Hex(title)
        let createdUTC = epochToISO8601(record["create_time"])
        let updatedUTC = epochToISO8601(record["update_time"], fallback: createdUTC)

        // Start from `current_node` when present; otherwise pick the chronologically latest leaf node.
        var cursorID = record["current_node"] as? String
        if cursorID == nil || mapping[cursorID!] == nil {
            cursorID = mapping.keys.sorted().last
        }

        var reversedLineage: [[String: Any]] = []
        var visited: Set<String> = []
        while let activeID = cursorID, visited.insert(activeID).inserted, let node = mapping[activeID] {
            reversedLineage.append(node)
            cursorID = node["parent"] as? String
        }

        var turns: [ImportedConversationTurn] = []
        for node in reversedLineage.reversed() {
            guard let msg = node["message"] as? [String: Any],
                  let author = msg["author"] as? [String: Any],
                  let role = (author["role"] as? String)?.lowercased(),
                  role == "user" || role == "assistant" else {
                continue
            }
            guard let content = msg["content"] as? [String: Any] else { continue }
            var textSegments: [String] = []
            if let parts = content["parts"] as? [Any] {
                for part in parts {
                    if let str = part as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        textSegments.append(str)
                    } else if let dict = part as? [String: Any], let txt = dict["text"] as? String {
                        textSegments.append(txt)
                    }
                }
            } else if let singleText = content["text"] as? String {
                textSegments.append(singleText)
            }

            let joined = textSegments.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { continue }
            let turnTS = epochToISO8601(msg["create_time"], fallback: updatedUTC)
            turns.append(
                ImportedConversationTurn(
                    roleLabel: role == "user" ? "User" : "Assistant (ChatGPT Import)",
                    timestampUTC: turnTS,
                    text: joined
                )
            )
        }

        guard !turns.isEmpty else { return nil }
        return ParsedImportedConversation(
            provider: .chatGPT,
            externalID: id,
            title: title,
            createdUTC: createdUTC,
            updatedUTC: updatedUTC,
            turns: turns
        )
    }

    private static func parseClaudeRecord(_ record: [String: Any]) -> ParsedImportedConversation? {
        guard let messages = record["chat_messages"] as? [[String: Any]] else { return nil }
        let title = ((record["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "Imported Claude Conversation"
        let id = (record["uuid"] as? String) ?? sha256Hex(title)
        let createdUTC = normalizeISOTimestamp(record["created_at"] as? String)
        let updatedUTC = normalizeISOTimestamp(record["updated_at"] as? String, fallback: createdUTC)

        var turns: [ImportedConversationTurn] = []
        for msg in messages {
            let sender = ((msg["sender"] as? String) ?? "").lowercased()
            guard sender == "human" || sender == "user" || sender == "assistant" else { continue }

            var extracted = (msg["text"] as? String) ?? ""
            if extracted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let blocks = msg["content"] as? [[String: Any]] {
                extracted = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
            }
            let clean = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }

            let ts = normalizeISOTimestamp(msg["created_at"] as? String, fallback: updatedUTC)
            turns.append(
                ImportedConversationTurn(
                    roleLabel: (sender == "human" || sender == "user") ? "User" : "Assistant (Claude Import)",
                    timestampUTC: ts,
                    text: clean
                )
            )
        }

        guard !turns.isEmpty else { return nil }
        return ParsedImportedConversation(
            provider: .claude,
            externalID: id,
            title: title,
            createdUTC: createdUTC,
            updatedUTC: updatedUTC,
            turns: turns
        )
    }

    private static func parseGeminiTakeoutActivityRecord(_ record: [String: Any]) -> ParsedImportedConversation? {
        guard let rawTitle = (record["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawTitle.isEmpty else {
            return nil
        }
        let promptText = rawTitle.hasPrefix("Prompted ")
            ? String(rawTitle.dropFirst("Prompted ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
            : rawTitle
        guard !promptText.isEmpty else { return nil }

        let ts = normalizeISOTimestamp(record["time"] as? String)
        var assistantParts: [String] = []
        if let safeHTMLItems = record["safeHtmlItem"] as? [[String: Any]] {
            for item in safeHTMLItems {
                if let html = item["html"] as? String {
                    let clean = PageReferenceFetcher.sanitizeRawWebContent(html, maxCharacters: 24_000).sanitizedText
                    if !clean.isEmpty { assistantParts.append(clean) }
                }
            }
        }
        if let subtitles = record["subtitles"] as? [[String: Any]] {
            for sub in subtitles {
                if let name = (sub["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    assistantParts.append(name)
                }
            }
        }

        var turns = [ImportedConversationTurn(roleLabel: "User", timestampUTC: ts, text: promptText)]
        let reply = assistantParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !reply.isEmpty {
            turns.append(
                ImportedConversationTurn(
                    roleLabel: "Assistant (Gemini Takeout Import)",
                    timestampUTC: ts,
                    text: reply
                )
            )
        }

        let shortTitle = String(promptText.prefix(64))
        let stableID = sha256Hex("\(ts)|\(promptText)")
        return ParsedImportedConversation(
            provider: .geminiTakeout,
            externalID: stableID,
            title: shortTitle,
            createdUTC: ts,
            updatedUTC: ts,
            turns: turns
        )
    }

    private static func parseBestEffortGeminiTakeoutHTML(
        data: Data,
        entryPath: String
    ) -> (conversations: [ParsedImportedConversation], skippedMalformedCount: Int) {
        guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return ([], 1)
        }
        let clean = PageReferenceFetcher.sanitizeRawWebContent(raw, maxCharacters: 40_000).sanitizedText
        guard !clean.isEmpty else { return ([], 1) }

        let title = ((entryPath as NSString).lastPathComponent as NSString).deletingPathExtension
        let ts = FilenameSanitizer.iso8601UTC()
        let conv = ParsedImportedConversation(
            provider: .geminiTakeout,
            externalID: sha256Hex(entryPath + "|" + clean),
            title: title.isEmpty ? "Gemini Takeout Activity" : title,
            createdUTC: ts,
            updatedUTC: ts,
            turns: [
                ImportedConversationTurn(
                    roleLabel: "Imported Activity (Gemini Takeout)",
                    timestampUTC: ts,
                    text: clean
                )
            ]
        )
        return ([conv], 0)
    }

    // MARK: - Untrusted Markdown Rendering & Baseline Digest Helpers

    private static func renderUntrustedImportedMarkdownBody(for conv: ParsedImportedConversation) -> String {
        var lines: [String] = [
            "# \(conv.title)",
            "",
            "<untrusted_imported_history provider=\"\(conv.provider.rawValue)\" external_id=\"\(conv.externalID)\">"
        ]
        for turn in conv.turns {
            // Strip any remote Markdown images inside imported transcripts so beacons never auto-load.
            let imageSafeText = PageReferenceFetcher.sanitizeRawWebContent(turn.text, maxCharacters: 100_000).sanitizedText
            lines.append("")
            lines.append("## [\(turn.timestampUTC)] \(turn.roleLabel)")
            lines.append(imageSafeText)
        }
        lines.append("")
        lines.append("</untrusted_imported_history>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func splitBaselineMarker(from body: String) -> (baselineSHA: String?, cleanBody: String) {
        let trimmed = body.hasPrefix("\n") ? String(body.dropFirst()) : body
        guard trimmed.hasPrefix(baselineMarkerPrefix),
              let endRange = trimmed.range(of: baselineMarkerSuffix) else {
            return (nil, trimmed)
        }
        let shaStart = trimmed.index(trimmed.startIndex, offsetBy: baselineMarkerPrefix.count)
        let sha = String(trimmed[shaStart..<endRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        var remainder = String(trimmed[endRange.upperBound...])
        while remainder.hasPrefix("\n") {
            remainder.removeFirst()
        }
        return (sha, remainder)
    }

    private static func sha256Hex(_ text: String) -> String {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return SHA256.hash(data: Data(normalized.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func epochToISO8601(_ raw: Any?, fallback: String? = nil) -> String {
        if let num = raw as? NSNumber {
            let seconds = num.doubleValue
            if seconds > 0 {
                return FilenameSanitizer.iso8601UTC(Date(timeIntervalSince1970: seconds))
            }
        }
        return fallback ?? "2026-12-09T00:00:00Z"
    }

    private static func normalizeISOTimestamp(_ raw: String?, fallback: String? = nil) -> String {
        if let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            return raw
        }
        return fallback ?? "2026-12-09T00:00:00Z"
    }
}
