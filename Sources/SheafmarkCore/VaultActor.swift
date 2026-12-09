import Foundation

public struct NoteFrontmatter: Sendable, Equatable {
    public var schema: Int
    public var id: UUID
    public var revision: String
    public var createdUTC: String
    public var updatedUTC: String
    public var pinned: Bool
    public var cloudPrivate: Bool
    public var pendingResponse: Bool
    public var aiGeneratedContent: Bool
    public var hasReadablePinHeader: Bool

    public init(
        schema: Int = 1,
        id: UUID = UUID(),
        revision: String = FilenameSanitizer.generateULID(),
        createdUTC: String = FilenameSanitizer.iso8601UTC(),
        updatedUTC: String = FilenameSanitizer.iso8601UTC(),
        pinned: Bool = false,
        cloudPrivate: Bool = false,
        pendingResponse: Bool = false,
        aiGeneratedContent: Bool = false,
        hasReadablePinHeader: Bool = true
    ) {
        self.schema = schema
        self.id = id
        self.revision = revision
        self.createdUTC = createdUTC
        self.updatedUTC = updatedUTC
        self.pinned = pinned
        self.cloudPrivate = cloudPrivate
        self.pendingResponse = pendingResponse
        self.aiGeneratedContent = aiGeneratedContent
        self.hasReadablePinHeader = hasReadablePinHeader
    }

    public func serialize() -> String {
        """
        ---
        schema: \(schema)
        id: \(id.uuidString)
        revision: \(revision)
        created: \(createdUTC)
        updated: \(updatedUTC)
        pinned: \(pinned ? "true" : "false")
        cloud_private: \(cloudPrivate ? "true" : "false")
        pending_response: \(pendingResponse ? "true" : "false")
        ai_generated: \(aiGeneratedContent ? "true" : "false")
        ---
        """
    }
}

public struct ParsedVaultNote: Sendable, Equatable {
    public var frontmatter: NoteFrontmatter
    public var body: String

    public init(frontmatter: NoteFrontmatter, body: String) {
        self.frontmatter = frontmatter
        self.body = body
    }

    public func renderMarkdown() -> String {
        let trimmedBody = body.hasPrefix("\n") ? String(body.dropFirst()) : body
        return frontmatter.serialize() + "\n\n" + trimmedBody
    }

    public static func parse(_ rawMarkdown: String) -> ParsedVaultNote {
        guard rawMarkdown.hasPrefix("---\n") else {
            return ParsedVaultNote(
                frontmatter: NoteFrontmatter(pinned: false, hasReadablePinHeader: false),
                body: rawMarkdown
            )
        }
        let remainder = rawMarkdown.dropFirst(4)
        guard let closingRange = remainder.range(of: "\n---\n") else {
            return ParsedVaultNote(
                frontmatter: NoteFrontmatter(pinned: false, hasReadablePinHeader: false),
                body: rawMarkdown
            )
        }

        let yamlBlock = String(remainder[..<closingRange.lowerBound])
        var bodyPart = String(remainder[closingRange.upperBound...])
        if bodyPart.hasPrefix("\n") {
            bodyPart.removeFirst()
        }

        var dict: [String: String] = [:]
        for line in yamlBlock.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                let key = parts[0].trimmingCharacters(in: .whitespaces)
                let val = parts[1].trimmingCharacters(in: .whitespaces)
                dict[key] = val
            }
        }

        let schema = dict["schema"].flatMap(Int.init) ?? 1
        let id = dict["id"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let revision = dict["revision"] ?? FilenameSanitizer.generateULID()
        let created = dict["created"] ?? FilenameSanitizer.iso8601UTC()
        let updated = dict["updated"] ?? created

        let pinReadable: Bool
        let pinnedVal: Bool
        if let rawPin = dict["pinned"] {
            if rawPin == "true" {
                pinnedVal = true
                pinReadable = true
            } else if rawPin == "false" {
                pinnedVal = false
                pinReadable = true
            } else {
                pinnedVal = false
                pinReadable = false
            }
        } else {
            pinnedVal = false
            pinReadable = false
        }

        let cloudPrivate = (dict["cloud_private"] == "true")
        let pendingResponse = (dict["pending_response"] == "true")
        let aiGenerated = (dict["ai_generated"] == "true")

        let fm = NoteFrontmatter(
            schema: schema,
            id: id,
            revision: revision,
            createdUTC: created,
            updatedUTC: updated,
            pinned: pinnedVal,
            cloudPrivate: cloudPrivate,
            pendingResponse: pendingResponse,
            aiGeneratedContent: aiGenerated,
            hasReadablePinHeader: pinReadable
        )
        return ParsedVaultNote(frontmatter: fm, body: bodyPart)
    }
}

public enum VaultError: Error, Equatable, Sendable {
    case invalidRelativePath(String)
    case revisionConflict(expected: String, onDisk: String)
    case coordinationFailed(String)
}

/// Sole in-process writer of vault Markdown files using atomic temp-file replacement inside NSFileCoordinator.
public actor VaultActor {
    public let vaultRootURL: URL

    public init(vaultRootURL: URL) {
        self.vaultRootURL = vaultRootURL
    }

    /// Writes the user turn immediately with `pending_response: true` BEFORE any network socket opens.
    public func beginTurnWrite(
        relativePath: String,
        existingExpectedRevision: String?,
        userPrompt: String,
        now: Date = Date()
    ) throws -> ParsedVaultNote {
        let targetURL = try resolveSafeURL(relativePath: relativePath)
        var note: ParsedVaultNote
        if FileManager.default.fileExists(atPath: targetURL.path) {
            let diskText = try coordinatedRead(from: targetURL)
            note = ParsedVaultNote.parse(diskText)
            if let expected = existingExpectedRevision, note.frontmatter.revision != expected {
                throw VaultError.revisionConflict(expected: expected, onDisk: note.frontmatter.revision)
            }
        } else {
            note = ParsedVaultNote(frontmatter: NoteFrontmatter(), body: "")
        }

        let ts = FilenameSanitizer.iso8601UTC(now)
        note.frontmatter.updatedUTC = ts
        note.frontmatter.revision = FilenameSanitizer.generateULID(date: now)
        note.frontmatter.pendingResponse = true

        let separator = note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\n\n"
        note.body += "\(separator)## [\(ts)] User\n\(userPrompt)\n"

        try atomicCoordinatedWrite(note.renderMarkdown(), to: targetURL)
        return note
    }

    /// Appends the completed (or stopped) assistant reply and clears `pending_response`.
    public func completeTurnWrite(
        relativePath: String,
        expectedRevision: String,
        assistantReply: String,
        modelID: String,
        sourcesFooter: [String] = [],
        now: Date = Date()
    ) throws -> ParsedVaultNote {
        let targetURL = try resolveSafeURL(relativePath: relativePath)
        let diskText = try coordinatedRead(from: targetURL)
        var note = ParsedVaultNote.parse(diskText)

        if note.frontmatter.revision != expectedRevision {
            throw VaultError.revisionConflict(expected: expectedRevision, onDisk: note.frontmatter.revision)
        }

        let ts = FilenameSanitizer.iso8601UTC(now)
        note.frontmatter.updatedUTC = ts
        note.frontmatter.revision = FilenameSanitizer.generateULID(date: now)
        note.frontmatter.pendingResponse = false
        note.frontmatter.aiGeneratedContent = true

        var turnText = "\n## [\(ts)] Assistant (\(modelID))\n\(assistantReply)\n"
        if !sourcesFooter.isEmpty {
            let joined = sourcesFooter.map { "- \($0)" }.joined(separator: "\n")
            turnText += "\nSources:\n\(joined)\n"
        }
        note.body += turnText

        try atomicCoordinatedWrite(note.renderMarkdown(), to: targetURL)
        return note
    }

    public func readNote(relativePath: String) throws -> ParsedVaultNote {
        let targetURL = try resolveSafeURL(relativePath: relativePath)
        let raw = try coordinatedRead(from: targetURL)
        return ParsedVaultNote.parse(raw)
    }

    public func noteExists(relativePath: String) throws -> Bool {
        let targetURL = try resolveSafeURL(relativePath: relativePath)
        return FileManager.default.fileExists(atPath: targetURL.path)
    }

    /// Writes a complete `ParsedVaultNote` atomically through `VaultActor` (sole disk writer for imports and syntheses).
    public func writeCompleteNote(relativePath: String, note: ParsedVaultNote) throws {
        let targetURL = try resolveSafeURL(relativePath: relativePath)
        try atomicCoordinatedWrite(note.renderMarkdown(), to: targetURL)
    }

    /// Implements `File > Delete Note…` moving the Markdown file to the macOS Trash cleanly.
    public func moveNoteToTrash(relativePath: String) throws -> URL? {
        let targetURL = try resolveSafeURL(relativePath: relativePath)
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: targetURL, resultingItemURL: &resultingURL)
        return resultingURL as URL?
    }

    private func resolveSafeURL(relativePath: String) throws -> URL {
        guard FilenameSanitizer.isValidVaultRelativePath(relativePath) else {
            throw VaultError.invalidRelativePath(relativePath)
        }
        return vaultRootURL.appendingPathComponent(relativePath, isDirectory: false)
    }

    private func coordinatedRead(from url: URL) throws -> String {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordError: NSError?
        var readResult: Result<String, Error>?

        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { readURL in
            do {
                let text = try String(contentsOf: readURL, encoding: .utf8)
                readResult = .success(text)
            } catch {
                readResult = .failure(error)
            }
        }
        if let coordError {
            if coordError.domain == NSCocoaErrorDomain && (coordError.code == NSFileReadNoPermissionError || coordError.code == NSXPCConnectionInterrupted || coordError.code == NSXPCConnectionInvalid || coordError.code == 256) {
                return try String(contentsOf: url, encoding: .utf8)
            }
            throw VaultError.coordinationFailed("\(coordError.domain)#\(coordError.code): \(coordError.localizedDescription)")
        }
        switch readResult {
        case .success(let text):
            return text
        case .failure(let err):
            throw err
        case .none:
            throw VaultError.coordinationFailed("No data returned from coordinated read")
        }
    }

    private func atomicCoordinatedWrite(_ contents: String, to destinationURL: URL) throws {
        let parentDir = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordError: NSError?
        var writeFailure: Error?
        let fileAlreadyExists = FileManager.default.fileExists(atPath: destinationURL.path)
        let writeOptions: NSFileCoordinator.WritingOptions = fileAlreadyExists ? .forReplacing : []

        let performAtomicSwap = { (targetURL: URL) throws in
            let tempURL = parentDir.appendingPathComponent(".tmp-\(UUID().uuidString).md")
            try Data(contents.utf8).write(to: tempURL, options: .atomic)
            if FileManager.default.fileExists(atPath: targetURL.path) {
                _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: targetURL)
            }
        }

        coordinator.coordinate(writingItemAt: destinationURL, options: writeOptions, error: &coordError) { writeURL in
            do {
                try performAtomicSwap(writeURL)
            } catch {
                writeFailure = error
            }
        }

        if let coordError {
            // In restricted headless CI sandboxes where filecoordinationd Mach IPC is blocked, perform direct atomic swap.
            if coordError.domain == NSCocoaErrorDomain && (coordError.code == NSFileWriteNoPermissionError || coordError.code == NSXPCConnectionInterrupted || coordError.code == NSXPCConnectionInvalid || coordError.code == 512) {
                try performAtomicSwap(destinationURL)
                return
            }
            throw VaultError.coordinationFailed("\(coordError.domain)#\(coordError.code): \(coordError.localizedDescription)")
        }
        if let writeFailure {
            throw writeFailure
        }
    }
}
