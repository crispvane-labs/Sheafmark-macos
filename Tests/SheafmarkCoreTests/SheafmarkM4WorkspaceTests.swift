import XCTest
@testable import SheafmarkCore

private final class InMemorySecretVaultBackend: SecretKeyVaultBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func saveSecret(_ secret: String, accountID: String, slot: KeychainSlotKind) throws {
        lock.lock()
        defer { lock.unlock() }
        storage["\(slot.rawValue):\(accountID)"] = secret
    }

    func readSecret(accountID: String, slot: KeychainSlotKind) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage["\(slot.rawValue):\(accountID)"]
    }

    func deleteSecret(accountID: String, slot: KeychainSlotKind) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: "\(slot.rawValue):\(accountID)")
    }
}

final class SheafmarkM4WorkspaceTests: XCTestCase {

    func testCustomModelDropdownOrderingAndConversationChildParentProjectCascade() {
        var prefs = ModelDropdownPreferences(
            orderedModelIDs: [
                "apple-foundation-on-device",
                "gemini-flash-free-tier",
                "claude-sonnet-paid",
                "gpt-flagship-paid"
            ]
        )

        // Move `claude-sonnet-paid` to the very top of the dropdown.
        prefs.moveUp(modelID: "claude-sonnet-paid")
        prefs.moveUp(modelID: "claude-sonnet-paid")
        XCTAssertEqual(prefs.orderedModelIDs.first, "claude-sonnet-paid")

        prefs.moveDown(modelID: "claude-sonnet-paid")
        XCTAssertEqual(prefs.orderedModelIDs[0], "apple-foundation-on-device")
        XCTAssertEqual(prefs.orderedModelIDs[1], "claude-sonnet-paid")

        // Configure Parent Project default (`Projects/Writing`) and Child Project override (`Projects/Writing/Essays/Reviews`).
        prefs.setProjectDefaultModel(folderPath: "Projects/Writing", modelID: "gemini-flash-free-tier")
        prefs.setProjectDefaultModel(folderPath: "Projects/Writing/Essays/Reviews", modelID: "claude-sonnet-paid")

        // 1. Unfiled folder inherits top ordered model.
        XCTAssertEqual(
            prefs.resolveActiveModelID(conversationModelOverride: nil, projectFolderPath: "Inbox"),
            "apple-foundation-on-device"
        )

        // 2. Intermediate nested child (`Projects/Writing/Essays`) inherits nearest ancestor (`Projects/Writing`).
        XCTAssertEqual(
            prefs.resolveActiveModelID(conversationModelOverride: nil, projectFolderPath: "Projects/Writing/Essays"),
            "gemini-flash-free-tier"
        )

        // 3. Leaf child folder uses its own Project model override.
        XCTAssertEqual(
            prefs.resolveActiveModelID(
                conversationModelOverride: nil,
                projectFolderPath: "Projects/Writing/Essays/Reviews"
            ),
            "claude-sonnet-paid"
        )

        // 4. Single-conversation explicit dropdown pick overrides all folder and global defaults.
        XCTAssertEqual(
            prefs.resolveActiveModelID(
                conversationModelOverride: "gpt-flagship-paid",
                projectFolderPath: "Projects/Writing/Essays/Reviews"
            ),
            "gpt-flagship-paid"
        )
    }

    func testUnlimitedPlusAPIKeyRegistryDefaultsToPaidMasksSecretsBlocksUnsafeCustomHostsAndForbidsRotation() async throws {
        XCTAssertFalse(APIKeyProfileRegistryActor.allowsAutomaticFreeKeyRotation)

        let memoryVault = InMemorySecretVaultBackend()
        let registry = APIKeyProfileRegistryActor(secretBackend: memoryVault)

        // 1. Default `+` row MUST default `userDeclaredFreeTier` to `false` (Paid) and mask secret to last 4 chars.
        let secretOne = "ephemeral-user-credential-alpha-7890"
        let row1 = try await registry.addPlusAPIKeyProfile(
            nickname: "Primary Writing Key",
            provider: .anthropic,
            rawSecretKey: secretOne
        )
        XCTAssertFalse(row1.userDeclaredFreeTier)
        XCTAssertEqual(row1.maskedKeySuffix, "••••7890")

        // Add multiple additional `+` keys (unbounded) across providers.
        let row2 = try await registry.addPlusAPIKeyProfile(
            nickname: "Secondary Research Key",
            provider: .gemini,
            rawSecretKey: "ephemeral-user-credential-beta-4321",
            userDeclaredFreeTier: true
        )
        let row3 = try await registry.addPlusAPIKeyProfile(
            nickname: "Confirmed Custom EU Gateway",
            provider: .customHTTPSHost(
                endpointURLString: "https://gateway.research-eu.example/v1/chat",
                userConfirmedJurisdiction: true
            ),
            rawSecretKey: "ephemeral-user-credential-gamma-9988"
        )

        let all = await registry.allProfiles()
        XCTAssertEqual(all.count, 3)

        // 2. Exported metadata JSON must NEVER contain any raw secret string.
        let jsonBytes = try await registry.exportNonSecretMetadataJSON()
        let jsonText = String(decoding: jsonBytes, as: UTF8.self)
        XCTAssertFalse(jsonText.contains(secretOne))
        XCTAssertFalse(jsonText.contains("ephemeral-user-credential"))
        XCTAssertTrue(jsonText.contains("••••7890"))

        // 3. Unconfirmed jurisdiction or private/HTTP custom host must be rejected before touching Keychain.
        do {
            _ = try await registry.addPlusAPIKeyProfile(
                nickname: "Unconfirmed Custom",
                provider: .customHTTPSHost(
                    endpointURLString: "https://gateway.example/v1",
                    userConfirmedJurisdiction: false
                ),
                rawSecretKey: "ephemeral-test-0001"
            )
            XCTFail("Expected customHostJurisdictionConfirmationRequired")
        } catch let err as APIKeyRegistryError {
            XCTAssertEqual(err, .customHostJurisdictionConfirmationRequired)
        }

        do {
            _ = try await registry.addPlusAPIKeyProfile(
                nickname: "SSRF Custom",
                provider: .customHTTPSHost(
                    endpointURLString: "https://192.168.1.25/v1",
                    userConfirmedJurisdiction: true
                ),
                rawSecretKey: "ephemeral-test-0002"
            )
            XCTFail("Expected unsafeCustomEndpointURL")
        } catch let err as APIKeyRegistryError {
            if case .unsafeCustomEndpointURL = err {
                // Expected
            } else {
                XCTFail("Unexpected error: \(err)")
            }
        }

        // 4. Explicit profile lookup returns exact bound key and clean deletion wipes Keychain secret.
        let resolved = try await registry.resolveExplicitSingleSecret(forProfileID: row2.id)
        XCTAssertEqual(resolved.secretKey, "ephemeral-user-credential-beta-4321")

        try await registry.removeAPIKeyProfile(id: row3.id)
        let afterDelete = await registry.allProfiles()
        XCTAssertEqual(afterDelete.count, 2)
    }

    func testAttachmentCoordinatorDefaultsInPlaceSkipsFileAndDirectorySymlinksAndEnforcesCeiling() async throws {
        XCTAssertTrue(AttachmentBookmarkCoordinator.defaultsToReferenceInPlace)
        XCTAssertEqual(AttachmentBookmarkCoordinator.defaultCopyCeilingBytes, 200 * 1_024 * 1_024)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m4d-attach-\(UUID().uuidString)", isDirectory: true)
        let sourceFolder = tempDir.appendingPathComponent("SourceDocs", isDirectory: true)
        let outsideSecretDir = tempDir.appendingPathComponent("OutsideVault", isDirectory: true)
        let vaultRoot = tempDir.appendingPathComponent("Vault", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideSecretDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultRoot, withIntermediateDirectories: true)

        let coordinator = AttachmentBookmarkCoordinator()

        // Create two regular files + a file symlink + a directory symlink pointing outside `SourceDocs`.
        let fileA = sourceFolder.appendingPathComponent("Notes.txt")
        let subDir = sourceFolder.appendingPathComponent("Subfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        let fileB = subDir.appendingPathComponent("notes.txt") // Case-insensitive collision with `Notes.txt`!
        try Data(repeating: 0x41, count: 2_048).write(to: fileA)
        try Data(repeating: 0x42, count: 3_072).write(to: fileB)

        let outsideSecretFile = outsideSecretDir.appendingPathComponent("secret.txt")
        try Data("DO_NOT_FOLLOW".utf8).write(to: outsideSecretFile)

        try FileManager.default.createSymbolicLink(
            at: sourceFolder.appendingPathComponent("file_link.txt"),
            withDestinationURL: outsideSecretFile
        )
        try FileManager.default.createSymbolicLink(
            at: sourceFolder.appendingPathComponent("dir_link"),
            withDestinationURL: outsideSecretDir
        )

        // 1. Default reference-in-place copies ZERO files into the Vault.
        let inPlace = try await coordinator.referenceInPlace(url: sourceFolder)
        if case .referencedInPlace(_, let name, let isDir) = inPlace {
            XCTAssertEqual(name, "SourceDocs")
            XCTAssertTrue(isDir)
        } else {
            XCTFail("Expected referencedInPlace")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: vaultRoot.appendingPathComponent("Projects/Essays/_attachments").path))

        // 2. Pre-flight preview skips both symlinks (`skippedSymlinkCount == 2`) and counts exact regular bytes (`5,120`).
        let preview = try await coordinator.previewCopyIntoAttachments(
            sourceURLs: [sourceFolder],
            ceilingBytes: 4_096
        )
        XCTAssertEqual(preview.eligibleRegularFileCount, 2)
        XCTAssertEqual(preview.totalEligibleBytes, 5_120)
        XCTAssertEqual(preview.skippedSymlinkCount, 2)
        XCTAssertFalse(preview.withinCeiling)

        // 3. Copy attempt exceeding ceiling is blocked before writing anything into `_attachments/`.
        do {
            _ = try await coordinator.copyIntoVaultAttachments(
                sourceURLs: [sourceFolder],
                scopeFolderRelativePath: "Projects/Essays",
                vaultRootURL: vaultRoot,
                ceilingBytes: 4_096
            )
            XCTFail("Expected copyExceedsConfiguredCeiling")
        } catch let err as AttachmentCoordinatorError {
            XCTAssertEqual(err, .copyExceedsConfiguredCeiling(totalBytes: 5_120, ceilingBytes: 4_096))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: vaultRoot.appendingPathComponent("Projects/Essays/_attachments").path))

        // 4. Within-ceiling copy writes regular files only, skips symlinks, and resolves case-insensitive name collision (`notes-2.txt`).
        let (copiedSelection, okPreview) = try await coordinator.copyIntoVaultAttachments(
            sourceURLs: [sourceFolder],
            scopeFolderRelativePath: "Projects/Essays",
            vaultRootURL: vaultRoot,
            ceilingBytes: 10_000
        )
        XCTAssertTrue(okPreview.withinCeiling)
        if case .copiedIntoVaultAttachments(let relPaths, let copiedBytes) = copiedSelection {
            XCTAssertEqual(copiedBytes, 5_120)
            XCTAssertEqual(relPaths.count, 2)
            XCTAssertTrue(relPaths.contains { $0.hasSuffix("/Notes.txt") })
            XCTAssertTrue(relPaths.contains { $0.hasSuffix("/notes-2.txt") })
        } else {
            XCTFail("Expected copiedIntoVaultAttachments")
        }
    }
}
