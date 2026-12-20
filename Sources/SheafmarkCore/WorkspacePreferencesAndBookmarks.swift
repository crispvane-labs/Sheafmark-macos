import Foundation
import Darwin

// MARK: - 1. User-Customizable Model Dropdown Ordering & Project/Chat Cascade

public struct ModelDropdownPreferences: Sendable, Equatable, Codable {
    public static let defaultLocalModelID = "apple-foundation-on-device"

    public private(set) var orderedModelIDs: [String]
    public private(set) var projectDefaultModelByFolder: [String: String]

    public init(
        orderedModelIDs: [String] = [ModelDropdownPreferences.defaultLocalModelID],
        projectDefaultModelByFolder: [String: String] = [:]
    ) {
        var seen: Set<String> = []
        let deduped = orderedModelIDs.filter { !$0.isEmpty && seen.insert($0).inserted }
        self.orderedModelIDs = deduped.isEmpty ? [Self.defaultLocalModelID] : deduped
        self.projectDefaultModelByFolder = projectDefaultModelByFolder
    }

    public mutating func registerModelIfMissing(_ modelID: String) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !orderedModelIDs.contains(trimmed) else { return }
        orderedModelIDs.append(trimmed)
    }

    public mutating func moveUp(modelID: String) {
        guard let idx = orderedModelIDs.firstIndex(of: modelID), idx > 0 else { return }
        orderedModelIDs.swapAt(idx, idx - 1)
    }

    public mutating func moveDown(modelID: String) {
        guard let idx = orderedModelIDs.firstIndex(of: modelID),
              idx + 1 < orderedModelIDs.count else { return }
        orderedModelIDs.swapAt(idx, idx + 1)
    }

    public mutating func replaceCustomOrder(_ newOrder: [String]) {
        var seen: Set<String> = []
        var updated = newOrder.filter { orderedModelIDs.contains($0) && seen.insert($0).inserted }
        for existing in orderedModelIDs where seen.insert(existing).inserted {
            updated.append(existing)
        }
        if !updated.isEmpty {
            orderedModelIDs = updated
        }
    }

    public mutating func setProjectDefaultModel(folderPath: String, modelID: String?) {
        let normalized = Self.normalizeFolderPath(folderPath)
        guard !normalized.isEmpty else { return }
        if let modelID, !modelID.isEmpty {
            registerModelIfMissing(modelID)
            projectDefaultModelByFolder[normalized] = modelID
        } else {
            projectDefaultModelByFolder.removeValue(forKey: normalized)
        }
    }

    /// Resolves active model strictly by `Conversation Override` -> `Nearest Child-to-Parent Project Default` -> `Top Ordered Model`.
    public func resolveActiveModelID(
        conversationModelOverride: String? = nil,
        projectFolderPath: String? = nil
    ) -> String {
        if let chatModel = conversationModelOverride?.trimmingCharacters(in: .whitespacesAndNewlines),
           !chatModel.isEmpty {
            return chatModel
        }

        if let folder = projectFolderPath {
            var cursor = Self.normalizeFolderPath(folder)
            while !cursor.isEmpty {
                if let match = projectDefaultModelByFolder[cursor] {
                    return match
                }
                if let slashIdx = cursor.lastIndex(of: "/") {
                    cursor = String(cursor[..<slashIdx])
                } else {
                    break
                }
            }
        }

        return orderedModelIDs.first ?? Self.defaultLocalModelID
    }

    private static func normalizeFolderPath(_ raw: String) -> String {
        raw.trimmingCharacters(in: CharacterSet(charactersIn: "/ ").union(.whitespacesAndNewlines))
    }
}

// MARK: - 2. Unlimited `+` API Key Profile Registry (Metadata-Only JSON + Keychain Secret Vault, Zero Key Rotation)

public enum SupportedProviderKind: Sendable, Equatable, Codable {
    case gemini
    case anthropic
    case openAI
    case xAI
    case groq
    case mistral
    case openRouter
    case customHTTPSHost(endpointURLString: String, userConfirmedJurisdiction: Bool)
}

public enum APIKeyRegistryError: Error, Equatable, Sendable {
    case emptySecretKey
    case emptyNickname
    case customHostJurisdictionConfirmationRequired
    case unsafeCustomEndpointURL(reason: String)
    case profileNotFound(UUID)
}

public protocol SecretKeyVaultBackend: Sendable {
    func saveSecret(_ secret: String, accountID: String, slot: KeychainSlotKind) throws
    func readSecret(accountID: String, slot: KeychainSlotKind) throws -> String?
    func deleteSecret(accountID: String, slot: KeychainSlotKind) throws
}

public struct ProductionKeychainVaultBackend: SecretKeyVaultBackend {
    private let store = KeychainStore()

    public init() {}

    public func saveSecret(_ secret: String, accountID: String, slot: KeychainSlotKind) throws {
        try store.saveKey(secret, accountID: accountID, slot: slot)
    }

    public func readSecret(accountID: String, slot: KeychainSlotKind) throws -> String? {
        try store.readKey(accountID: accountID, slot: slot)
    }

    public func deleteSecret(accountID: String, slot: KeychainSlotKind) throws {
        try store.deleteKey(accountID: accountID, slot: slot)
    }
}

/// Non-secret profile row for `Settings > API Keys` (`+` button). Raw API keys NEVER reside in this struct or JSON preferences.
public struct APIKeyProfileRow: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public var nickname: String
    public let provider: SupportedProviderKind
    /// Defaults strictly to `false` (**Paid**) per Canonical v3.1 Section 6.1 so unverified keys never slip past cost previews.
    public var userDeclaredFreeTier: Bool
    public let maskedKeySuffix: String
    public var verifiedModelIDs: [String]
    public let createdUTC: String
}

/// Manages unlimited `+` API key profile rows while enforcing zero preset keys and zero automatic free-key rotation.
public actor APIKeyProfileRegistryActor {
    public static let deviceOnlyKeychainDisclosure =
        "API keys are stored exclusively in your Mac's local Keychain (This Device Only) and do not transfer across Macs."
    public static let allowsAutomaticFreeKeyRotation = false

    private let secretBackend: any SecretKeyVaultBackend
    private var profiles: [APIKeyProfileRow] = []

    public init(
        secretBackend: any SecretKeyVaultBackend = ProductionKeychainVaultBackend(),
        restoredMetadataRows: [APIKeyProfileRow] = []
    ) {
        self.secretBackend = secretBackend
        self.profiles = restoredMetadataRows
    }

    public func allProfiles() -> [APIKeyProfileRow] {
        profiles
    }

    /// Adds a new `+` API key row, defaulting `userDeclaredFreeTier` to `false` (**Paid**) and saving raw secret only to Keychain.
    public func addPlusAPIKeyProfile(
        nickname: String,
        provider: SupportedProviderKind,
        rawSecretKey: String,
        userDeclaredFreeTier: Bool = false,
        verifiedModelIDs: [String] = [],
        slot: KeychainSlotKind = .standardChatKey,
        now: Date = Date()
    ) throws -> APIKeyProfileRow {
        let cleanNick = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanNick.isEmpty else {
            throw APIKeyRegistryError.emptyNickname
        }
        let cleanSecret = rawSecretKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSecret.isEmpty else {
            throw APIKeyRegistryError.emptySecretKey
        }

        if case .customHTTPSHost(let rawURLString, let confirmedJurisdiction) = provider {
            guard confirmedJurisdiction else {
                throw APIKeyRegistryError.customHostJurisdictionConfirmationRequired
            }
            guard let url = URL(string: rawURLString) else {
                throw APIKeyRegistryError.unsafeCustomEndpointURL(reason: "Malformed custom HTTPS URL.")
            }
            if let unsafeReason = PageReferenceFetcher.validatePublicHTTPSURL(url) {
                throw APIKeyRegistryError.unsafeCustomEndpointURL(reason: unsafeReason)
            }
        }

        let profileID = UUID()
        try secretBackend.saveSecret(cleanSecret, accountID: profileID.uuidString, slot: slot)

        let row = APIKeyProfileRow(
            id: profileID,
            nickname: cleanNick,
            provider: provider,
            userDeclaredFreeTier: userDeclaredFreeTier,
            maskedKeySuffix: Self.maskSecretForDisplay(cleanSecret),
            verifiedModelIDs: verifiedModelIDs,
            createdUTC: FilenameSanitizer.iso8601UTC(now)
        )
        profiles.append(row)
        return row
    }

    public func removeAPIKeyProfile(id: UUID, slot: KeychainSlotKind = .standardChatKey) throws {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else {
            throw APIKeyRegistryError.profileNotFound(id)
        }
        try secretBackend.deleteSecret(accountID: id.uuidString, slot: slot)
        profiles.remove(at: idx)
    }

    /// Resolves the single explicit user-selected profile without rotating across sibling free keys when rate-limited.
    public func resolveExplicitSingleSecret(
        forProfileID id: UUID,
        slot: KeychainSlotKind = .standardChatKey
    ) throws -> (profile: APIKeyProfileRow, secretKey: String) {
        guard let row = profiles.first(where: { $0.id == id }) else {
            throw APIKeyRegistryError.profileNotFound(id)
        }
        guard let secret = try secretBackend.readSecret(accountID: id.uuidString, slot: slot),
              !secret.isEmpty else {
            throw APIKeyRegistryError.emptySecretKey
        }
        return (row, secret)
    }

    /// Exports strictly non-secret metadata rows as JSON for container preferences (guaranteed zero raw key leakage).
    public func exportNonSecretMetadataJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(profiles)
    }

    public static func maskSecretForDisplay(_ rawSecret: String) -> String {
        let trimmed = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 4 else {
            return "••••"
        }
        return "••••" + String(trimmed.suffix(4))
    }
}

// MARK: - 3. In-Place Security-Scoped Bookmarks & `200 MB` Symlink-Safe `_attachments/` Copy Coordinator

public enum AttachmentStorageSelection: Sendable, Equatable {
    /// Default zero-copy mode referencing user-selected files/folders in place so cloud drives are never bloated (Canonical v3.1 §1.2 #4).
    case referencedInPlace(bookmarkData: Data, displayName: String, isDirectory: Bool)
    /// Optional copy into `<scope>/_attachments/` after passing `200 MB` pre-flight preview & symlink skip.
    case copiedIntoVaultAttachments(vaultRelativePaths: [String], totalCopiedBytes: Int64)
}

public struct AttachmentCopyPreflightPreview: Sendable, Equatable {
    public let eligibleRegularFileCount: Int
    public let totalEligibleBytes: Int64
    public let skippedSymlinkCount: Int
    public let configuredCeilingBytes: Int64
    public let withinCeiling: Bool
}

public enum AttachmentCoordinatorError: Error, Equatable, Sendable {
    case invalidTargetAttachmentsPath(String)
    case copyExceedsConfiguredCeiling(totalBytes: Int64, ceilingBytes: Int64)
    case noRegularFilesToCopy
    case bookmarkCreationFailed
}

/// Coordinates default in-place security-scoped file/folder references and symlink-skipping `200 MB`-capped `_attachments/` copies.
public actor AttachmentBookmarkCoordinator {
    public static let defaultCopyCeilingBytes: Int64 = 200 * 1_024 * 1_024 // 200 MB
    public static let defaultsToReferenceInPlace = true

    public init() {}

    /// Creates a zero-copy in-place attachment reference (using security-scoped bookmark data when available on macOS).
    public func referenceInPlace(url: URL) throws -> AttachmentStorageSelection {
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let bookmark: Data
        if let scoped = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            bookmark = scoped
        } else if let plain = try? url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            bookmark = plain
        } else {
            throw AttachmentCoordinatorError.bookmarkCreationFailed
        }
        return .referencedInPlace(
            bookmarkData: bookmark,
            displayName: url.lastPathComponent,
            isDirectory: isDir
        )
    }

    /// Previews file count, total byte size, and skipped symlinks BEFORE copying anything into `_attachments/`.
    public func previewCopyIntoAttachments(
        sourceURLs: [URL],
        ceilingBytes: Int64 = AttachmentBookmarkCoordinator.defaultCopyCeilingBytes
    ) throws -> AttachmentCopyPreflightPreview {
        let scan = try Self.collectRegularFilesSkippingAllSymlinks(sourceURLs: sourceURLs)
        return AttachmentCopyPreflightPreview(
            eligibleRegularFileCount: scan.files.count,
            totalEligibleBytes: scan.totalBytes,
            skippedSymlinkCount: scan.skippedSymlinks,
            configuredCeilingBytes: ceilingBytes,
            withinCeiling: scan.totalBytes <= ceilingBytes
        )
    }

    /// Copies regular files into `<scopeFolder>/_attachments/` strictly when within `ceilingBytes`, skipping all symlinks.
    public func copyIntoVaultAttachments(
        sourceURLs: [URL],
        scopeFolderRelativePath: String,
        vaultRootURL: URL,
        ceilingBytes: Int64 = AttachmentBookmarkCoordinator.defaultCopyCeilingBytes
    ) throws -> (selection: AttachmentStorageSelection, preview: AttachmentCopyPreflightPreview) {
        let cleanScope = scopeFolderRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let attachmentsRelDir = cleanScope.isEmpty ? "_attachments" : "\(cleanScope)/_attachments"
        guard FilenameSanitizer.isValidVaultRelativePath(attachmentsRelDir) else {
            throw AttachmentCoordinatorError.invalidTargetAttachmentsPath(attachmentsRelDir)
        }

        let scan = try Self.collectRegularFilesSkippingAllSymlinks(sourceURLs: sourceURLs)
        let preview = AttachmentCopyPreflightPreview(
            eligibleRegularFileCount: scan.files.count,
            totalEligibleBytes: scan.totalBytes,
            skippedSymlinkCount: scan.skippedSymlinks,
            configuredCeilingBytes: ceilingBytes,
            withinCeiling: scan.totalBytes <= ceilingBytes
        )

        guard scan.totalBytes <= ceilingBytes else {
            throw AttachmentCoordinatorError.copyExceedsConfiguredCeiling(
                totalBytes: scan.totalBytes,
                ceilingBytes: ceilingBytes
            )
        }
        guard !scan.files.isEmpty else {
            throw AttachmentCoordinatorError.noRegularFilesToCopy
        }

        let targetDirURL = vaultRootURL.appendingPathComponent(attachmentsRelDir, isDirectory: true)
        try FileManager.default.createDirectory(at: targetDirURL, withIntermediateDirectories: true)

        var existingLowerNames: Set<String> = Set(
            ((try? FileManager.default.contentsOfDirectory(atPath: targetDirURL.path)) ?? []).map { $0.lowercased() }
        )
        var writtenRelPaths: [String] = []

        for sourceFile in scan.files {
            let safeName = FilenameSanitizer.sanitizeFilename(
                sourceFile.lastPathComponent,
                existingLowercasedNames: existingLowerNames
            )
            existingLowerNames.insert(safeName.lowercased())

            let destURL = targetDirURL.appendingPathComponent(safeName, isDirectory: false)
            let data = try Data(contentsOf: sourceFile)
            try data.write(to: destURL, options: .atomic)
            writtenRelPaths.append("\(attachmentsRelDir)/\(safeName)")
        }

        return (
            .copiedIntoVaultAttachments(vaultRelativePaths: writtenRelPaths, totalCopiedBytes: scan.totalBytes),
            preview
        )
    }

    // MARK: - Private `lstat`-Backed Recursive Walker (Never Follows File or Directory Symlinks)

    private static func collectRegularFilesSkippingAllSymlinks(
        sourceURLs: [URL]
    ) throws -> (files: [URL], totalBytes: Int64, skippedSymlinks: Int) {
        var regularFiles: [URL] = []
        var totalBytes: Int64 = 0
        var skippedSymlinks = 0

        func walk(_ url: URL) throws {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { return }
            let modeType = st.st_mode & S_IFMT
            if modeType == S_IFLNK {
                skippedSymlinks += 1
                return
            }
            if modeType == S_IFREG {
                regularFiles.append(url)
                totalBytes += Int64(max(0, st.st_size))
                return
            }
            if modeType == S_IFDIR {
                let children = (try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )) ?? []
                for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    try walk(child)
                }
            }
        }

        for root in sourceURLs {
            try walk(root)
        }
        return (regularFiles, totalBytes, skippedSymlinks)
    }
}
