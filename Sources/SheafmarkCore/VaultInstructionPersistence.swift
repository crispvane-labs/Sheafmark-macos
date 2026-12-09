import Foundation

public enum ScopedInstructionLayer: String, Sendable, Equatable, CaseIterable {
    case pinned = "Pinned"
    case project = "Project"
    case chat = "Chat"
}

public struct ScopedVaultInstructionState: Sendable, Equatable {
    public let instructionText: String
    public let hasSavedFile: Bool
    public let isFolderCloudPrivate: Bool
    public let inheritedCloudPrivateFromParent: Bool
    public let targetRelativePath: String

    public init(
        instructionText: String,
        hasSavedFile: Bool,
        isFolderCloudPrivate: Bool,
        inheritedCloudPrivateFromParent: Bool,
        targetRelativePath: String
    ) {
        self.instructionText = instructionText
        self.hasSavedFile = hasSavedFile
        self.isFolderCloudPrivate = isFolderCloudPrivate
        self.inheritedCloudPrivateFromParent = inheritedCloudPrivateFromParent
        self.targetRelativePath = targetRelativePath
    }
}

/// Loads and persists scoped Custom Instructions (`Pinned`, `Project`, `Chat`) and folder `cloud_private` flags as real Vault Markdown files via `VaultActor`.
public enum VaultInstructionPersistence {
    public static let defaultNeutralInstructionText =
        "Write clearly, concisely, and respectfully in a neutral, objective tone with short paragraphs and active verbs."

    public static let pinnedInstructionsRelativePath = "Custom Instructions/pinned_instructions.md"

    public static func normalizedProjectFolder(for selectedFolderPath: String) -> String {
        let trimmed = selectedFolderPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty || trimmed == "." || trimmed == "AI memories" || trimmed == "Custom Instructions" {
            return "Inbox"
        }
        return trimmed
    }

    public static func projectFileRelativePath(forFolder folderPath: String) -> String {
        "\(normalizedProjectFolder(for: folderPath))/_project.md"
    }

    public static func parentToChildProjectFolders(forFolder folderPath: String) -> [String] {
        let normalized = normalizedProjectFolder(for: folderPath)
        let components = normalized.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard !components.isEmpty else { return ["Inbox"] }
        var chain: [String] = []
        var prefix = ""
        for comp in components {
            prefix = prefix.isEmpty ? comp : "\(prefix)/\(comp)"
            chain.append(prefix)
        }
        return chain
    }

    public static func chatInstructionRelativePath(forNoteRelativePath noteRelPath: String?) -> String {
        guard let raw = noteRelPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              FilenameSanitizer.isValidVaultRelativePath(raw) else {
            return "Inbox/_chat_instructions.md"
        }
        if raw.hasSuffix("_instructions.md") {
            return raw
        }
        if raw.lowercased().hasSuffix(".md") {
            let base = String(raw.dropLast(3))
            let candidate = "\(base)_instructions.md"
            if FilenameSanitizer.isValidVaultRelativePath(candidate) {
                return candidate
            }
        }
        return "Inbox/_chat_instructions.md"
    }

    public static func targetRelativePath(
        for scope: ScopedInstructionLayer,
        folderPath: String,
        selectedNoteRelativePath: String?
    ) -> String {
        switch scope {
        case .pinned:
            return pinnedInstructionsRelativePath
        case .project:
            return projectFileRelativePath(forFolder: folderPath)
        case .chat:
            return chatInstructionRelativePath(forNoteRelativePath: selectedNoteRelativePath)
        }
    }

    public static func loadAllPinnedNotes(vault: VaultActor) async -> [(filename: String, note: ParsedVaultNote)] {
        let pinnedDir = vault.vaultRootURL.appendingPathComponent("Custom Instructions", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: pinnedDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let mdFiles = entries
            .filter { $0.pathExtension.lowercased() == "md" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        var results: [(filename: String, note: ParsedVaultNote)] = []
        for fileURL in mdFiles {
            let filename = fileURL.lastPathComponent
            let relPath = "Custom Instructions/\(filename)"
            if let note = try? await vault.readNote(relativePath: relPath) {
                results.append((filename: filename, note: note))
            }
        }
        return results
    }

    public static func loadProjectChain(
        vault: VaultActor,
        folderPath: String
    ) async -> [(folderPath: String, projectNote: ParsedVaultNote)] {
        let folders = parentToChildProjectFolders(forFolder: folderPath)
        var chain: [(folderPath: String, projectNote: ParsedVaultNote)] = []
        for folder in folders {
            let relPath = "\(folder)/_project.md"
            if (try? await vault.noteExists(relativePath: relPath)) == true,
               let note = try? await vault.readNote(relativePath: relPath) {
                chain.append((folderPath: folder, projectNote: note))
            }
        }
        return chain
    }

    public static func loadScopedState(
        vault: VaultActor,
        scope: ScopedInstructionLayer,
        folderPath: String,
        selectedNoteRelativePath: String?
    ) async -> ScopedVaultInstructionState {
        let targetRelPath = targetRelativePath(
            for: scope,
            folderPath: folderPath,
            selectedNoteRelativePath: selectedNoteRelativePath
        )

        let projectChain = await loadProjectChain(vault: vault, folderPath: folderPath)
        let currentFolder = normalizedProjectFolder(for: folderPath)
        var inheritedPrivate = false
        var directFolderPrivate = false
        for (layerFolder, note) in projectChain {
            if note.frontmatter.cloudPrivate {
                if layerFolder == currentFolder {
                    directFolderPrivate = true
                } else {
                    inheritedPrivate = true
                }
            }
        }
        let effectiveCloudPrivate = directFolderPrivate || inheritedPrivate

        if (try? await vault.noteExists(relativePath: targetRelPath)) == true,
           let existing = try? await vault.readNote(relativePath: targetRelPath) {
            return ScopedVaultInstructionState(
                instructionText: existing.body.trimmingCharacters(in: .whitespacesAndNewlines),
                hasSavedFile: true,
                isFolderCloudPrivate: effectiveCloudPrivate,
                inheritedCloudPrivateFromParent: inheritedPrivate,
                targetRelativePath: targetRelPath
            )
        }

        let fallbackText = (scope == .project) ? defaultNeutralInstructionText : ""
        return ScopedVaultInstructionState(
            instructionText: fallbackText,
            hasSavedFile: false,
            isFolderCloudPrivate: effectiveCloudPrivate,
            inheritedCloudPrivateFromParent: inheritedPrivate,
            targetRelativePath: targetRelPath
        )
    }

    @discardableResult
    public static func saveScopedInstruction(
        vault: VaultActor,
        scope: ScopedInstructionLayer,
        folderPath: String,
        selectedNoteRelativePath: String?,
        instructionText: String,
        isCloudPrivateFolder: Bool,
        now: Date = Date()
    ) async throws -> String {
        let targetRelPath = targetRelativePath(
            for: scope,
            folderPath: folderPath,
            selectedNoteRelativePath: selectedNoteRelativePath
        )

        let existing = (try? await vault.noteExists(relativePath: targetRelPath)) == true
            ? (try? await vault.readNote(relativePath: targetRelPath))
            : nil

        let ts = FilenameSanitizer.iso8601UTC(now)
        var fm = existing?.frontmatter ?? NoteFrontmatter(createdUTC: ts, updatedUTC: ts)
        fm.updatedUTC = ts
        fm.revision = FilenameSanitizer.generateULID(date: now)
        fm.hasReadablePinHeader = true

        switch scope {
        case .pinned:
            fm.pinned = true
            fm.cloudPrivate = false
        case .project:
            fm.pinned = false
            fm.cloudPrivate = isCloudPrivateFolder
        case .chat:
            fm.pinned = false
            fm.cloudPrivate = isCloudPrivateFolder
        }

        let cleanBody = instructionText.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = ParsedVaultNote(frontmatter: fm, body: cleanBody.isEmpty ? "" : cleanBody + "\n")
        try await vault.writeCompleteNote(relativePath: targetRelPath, note: note)
        return targetRelPath
    }

    @discardableResult
    public static func saveFolderCloudPrivate(
        vault: VaultActor,
        folderPath: String,
        isCloudPrivate: Bool,
        fallbackProjectInstructionText: String? = nil,
        now: Date = Date()
    ) async throws -> String {
        let projectRelPath = projectFileRelativePath(forFolder: folderPath)
        let existing = (try? await vault.noteExists(relativePath: projectRelPath)) == true
            ? (try? await vault.readNote(relativePath: projectRelPath))
            : nil

        let ts = FilenameSanitizer.iso8601UTC(now)
        var fm = existing?.frontmatter ?? NoteFrontmatter(createdUTC: ts, updatedUTC: ts)
        fm.updatedUTC = ts
        fm.revision = FilenameSanitizer.generateULID(date: now)
        fm.pinned = false
        fm.cloudPrivate = isCloudPrivate
        fm.hasReadablePinHeader = true

        let body: String
        if let existingBody = existing?.body {
            body = existingBody
        } else if let fallback = fallbackProjectInstructionText?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !fallback.isEmpty {
            body = fallback + "\n"
        } else {
            body = ""
        }

        let note = ParsedVaultNote(frontmatter: fm, body: body)
        try await vault.writeCompleteNote(relativePath: projectRelPath, note: note)
        return projectRelPath
    }

    /// Assembles a live `CustomInstructionCascade` from real persisted Vault `.md` files (with optional active unsaved editor text merged into its scope).
    public static func buildLiveCascade(
        vault: VaultActor,
        folderPath: String,
        selectedNoteRelativePath: String?,
        activeEditorScope: ScopedInstructionLayer? = nil,
        activeEditorText: String? = nil,
        conversationIsCloudPrivate: Bool = false
    ) async -> CustomInstructionCascade {
        var pinnedNotes = await loadAllPinnedNotes(vault: vault)
        var projectChain = await loadProjectChain(vault: vault, folderPath: folderPath)

        let chatRelPath = chatInstructionRelativePath(forNoteRelativePath: selectedNoteRelativePath)
        var chatBody = ""
        var chatCloudPrivate = conversationIsCloudPrivate
        if (try? await vault.noteExists(relativePath: chatRelPath)) == true,
           let chatNote = try? await vault.readNote(relativePath: chatRelPath) {
            chatBody = chatNote.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if chatNote.frontmatter.cloudPrivate {
                chatCloudPrivate = true
            }
        }

        if let scope = activeEditorScope,
           let rawText = activeEditorText?.trimmingCharacters(in: .whitespacesAndNewlines) {
            switch scope {
            case .pinned:
                let filename = "pinned_instructions.md"
                pinnedNotes.removeAll { $0.filename == filename }
                if !rawText.isEmpty {
                    pinnedNotes.append((
                        filename: filename,
                        note: ParsedVaultNote(frontmatter: NoteFrontmatter(pinned: true), body: rawText)
                    ))
                }
            case .project:
                let currentFolder = normalizedProjectFolder(for: folderPath)
                let existingPrivate = projectChain.first { $0.folderPath == currentFolder }?.projectNote.frontmatter.cloudPrivate ?? conversationIsCloudPrivate
                projectChain.removeAll { $0.folderPath == currentFolder }
                if !rawText.isEmpty || existingPrivate {
                    projectChain.append((
                        folderPath: currentFolder,
                        projectNote: ParsedVaultNote(
                            frontmatter: NoteFrontmatter(cloudPrivate: existingPrivate),
                            body: rawText
                        )
                    ))
                }
            case .chat:
                chatBody = rawText
            }
        }

        return CustomInstructionCascade(
            pinnedFolderNotes: pinnedNotes,
            projectChainParentToChild: projectChain,
            conversationInstructions: chatBody,
            conversationIsCloudPrivate: chatCloudPrivate
        )
    }
}
