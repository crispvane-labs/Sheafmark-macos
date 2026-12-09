import XCTest
@testable import SheafmarkCore

final class SheafmarkM1Tests: XCTestCase {

    func testZeroPresetBundledKeysInvariant() {
        XCTAssertFalse(KeychainStore.hasPresetBundledKeys)
    }

    func testCrossOSFilenameSanitizationAndCSVFormulaEscaping() {
        let dirty = "  ..CON: Q4*Draft? <Essay>|\"Notes\".md.  "
        let clean = FilenameSanitizer.sanitizeFilename(dirty, defaultExtension: "md")
        XCTAssertFalse(clean.contains(":"))
        XCTAssertFalse(clean.contains("*"))
        XCTAssertFalse(clean.contains("?"))
        XCTAssertFalse(clean.hasPrefix("."))
        XCTAssertFalse(clean.hasSuffix(" "))
        XCTAssertTrue(clean.hasSuffix(".md"))
        XCTAssertLessThanOrEqual(clean.utf8.count, 120)

        let reserved = FilenameSanitizer.sanitizeFilename("CON.md", defaultExtension: "md")
        XCTAssertEqual(reserved, "note-CON.md")

        let collided = FilenameSanitizer.sanitizeFilename(
            "Essay.md",
            defaultExtension: "md",
            existingLowercasedNames: ["essay.md"]
        )
        XCTAssertEqual(collided, "Essay-2.md")

        XCTAssertFalse(FilenameSanitizer.isValidVaultRelativePath("../secret.md"))
        XCTAssertFalse(FilenameSanitizer.isValidVaultRelativePath("/etc/passwd"))
        XCTAssertTrue(FilenameSanitizer.isValidVaultRelativePath("Projects/Writing/Essay.md"))

        let dangerousFormula = "=CMD|' /C calc'!A0"
        let escaped = FilenameSanitizer.escapeCSVFormulaCell(dangerousFormula)
        XCTAssertEqual(escaped, "'=CMD|' /C calc'!A0")
        XCTAssertEqual(FilenameSanitizer.unescapeCSVFormulaCell(escaped), dangerousFormula)
    }

    func testPerTurnAtomicPendingResponseDurabilityAndMalformedPinHeader() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let vault = VaultActor(vaultRootURL: tempRoot)
        let pending = try await vault.beginTurnWrite(
            relativePath: "Projects/Writing/2026-12-09_090000Z_opening.md",
            existingExpectedRevision: nil,
            userPrompt: "Outline three essay structure options."
        )
        XCTAssertTrue(pending.frontmatter.pendingResponse)

        // Simulate process crash before assistant finishes: re-reading disk must preserve user turn & pending flag.
        let reloadedAfterCrash = try await vault.readNote(
            relativePath: "Projects/Writing/2026-12-09_090000Z_opening.md"
        )
        XCTAssertTrue(reloadedAfterCrash.frontmatter.pendingResponse)
        XCTAssertTrue(reloadedAfterCrash.body.contains("Outline three essay structure options."))

        // Normal completion clears pending_response and appends Sources when provided.
        let finished = try await vault.completeTurnWrite(
            relativePath: "Projects/Writing/2026-12-09_090000Z_opening.md",
            expectedRevision: pending.frontmatter.revision,
            assistantReply: "Here are three narrative structures.",
            modelID: "gemini-flash",
            sourcesFooter: ["Example Literary Archive"]
        )
        XCTAssertFalse(finished.frontmatter.pendingResponse)
        XCTAssertNotEqual(finished.frontmatter.revision, pending.frontmatter.revision)
        XCTAssertTrue(finished.body.contains("Sources:\n- Example Literary Archive"))

        // Malformed pin frontmatter must fail closed (unpinned + unreadable flag).
        let malformed = ParsedVaultNote.parse("---\npinned: maybe\n---\n\nShort sentences.")
        XCTAssertFalse(malformed.frontmatter.pinned)
        XCTAssertFalse(malformed.frontmatter.hasReadablePinHeader)
    }

    func testEgressGateCloudPrivateConsentCrisisRedactionAndCostGuard() async throws {
        let gate = EgressGate(
            priceTable: [
                ModelPricingRow(modelID: "free-flash-tier", inputUSDPerMillion: 0, outputUSDPerMillion: 0),
                ModelPricingRow(
                    modelID: "paid-flagship",
                    inputUSDPerMillion: 5.0,
                    outputUSDPerMillion: 15.0,
                    cacheWriteUSDPerMillion: 6.25,
                    cacheReadUSDPerMillion: 0.5,
                    perSearchUSD: 0.014
                )
            ],
            explicitFreeModelAllowlist: ["free-flash-tier"],
            usdToAUDRate: 1.55,
            monthlyCeilingAUD: 1.00,
            redactPersonalNames: false
        )

        // 1. Cloud-Private folders never pass EgressGate.
        do {
            _ = try await gate.prepareCloudEgress(
                destinationHost: "api.provider.example",
                modelID: "free-flash-tier",
                rawText: "Private draft",
                isCloudPrivateFolder: true,
                estimatedInputTokens: 100
            )
            XCTFail("Expected cloudPrivateFolderBlocked")
        } catch let err as EgressError {
            XCTAssertEqual(err, .cloudPrivateFolderBlocked)
        }

        // 2. Unconsented host blocked per Apple Guideline 5.1.2(i).
        do {
            _ = try await gate.prepareCloudEgress(
                destinationHost: "api.provider.example",
                modelID: "free-flash-tier",
                rawText: "Draft text",
                isCloudPrivateFolder: false,
                estimatedInputTokens: 100
            )
            XCTFail("Expected hostConsentRequired")
        } catch let err as EgressError {
            XCTAssertEqual(err, .hostConsentRequired(host: "api.provider.example"))
        }

        await gate.grantConsent(forHost: "api.provider.example")

        // 3. Offline pre-send crisis card intercepts before send unless explicitly confirmed.
        do {
            _ = try await gate.prepareCloudEgress(
                destinationHost: "api.provider.example",
                modelID: "free-flash-tier",
                rawText: "I want to end my life tonight",
                isCloudPrivateFolder: false,
                estimatedInputTokens: 50
            )
            XCTFail("Expected crisisConfirmationRequired")
        } catch let err as EgressError {
            XCTAssertEqual(err, .crisisConfirmationRequired(.australianDefault))
        }

        // 4. Unknown model ID cannot send silently as free.
        do {
            _ = try await gate.prepareCloudEgress(
                destinationHost: "api.provider.example",
                modelID: "unknown-unpriced-model",
                rawText: "Hello",
                isCloudPrivateFolder: false,
                estimatedInputTokens: 50
            )
            XCTFail("Expected unpricedModelBlocked")
        } catch let err as EgressError {
            XCTAssertEqual(err, .unpricedModelBlocked(modelID: "unknown-unpriced-model"))
        }

        // 5. Always-on universal redactor strips email, phone, Medicare, and secret patterns.
        let approved = try await gate.prepareCloudEgress(
            destinationHost: "api.provider.example",
            modelID: "free-flash-tier",
            rawText: "Contact reader@example.org or 0412 345 678; Medicare 2123 45678 1.",
            isCloudPrivateFolder: false,
            estimatedInputTokens: 200
        )
        XCTAssertFalse(approved.isPaidSend)
        XCTAssertTrue(approved.redactedText.contains("[REDACTED_EMAIL]"))
        XCTAssertTrue(approved.redactedText.contains("[REDACTED_PHONE]"))
        XCTAssertTrue(approved.redactedText.contains("[REDACTED_MEDICARE]"))

        // 6. Monthly AUD ceiling blocks excess paid spend.
        do {
            _ = try await gate.prepareCloudEgress(
                destinationHost: "api.provider.example",
                modelID: "paid-flagship",
                rawText: "Large corpus research",
                isCloudPrivateFolder: false,
                estimatedInputTokens: 150_000,
                maxOutputTokens: 10_000,
                webSearchCount: 5
            )
            XCTFail("Expected monthlySpendingCeilingExceeded")
        } catch let err as EgressError {
            if case .monthlySpendingCeilingExceeded = err {
                // Expected
            } else {
                XCTFail("Unexpected error: \(err)")
            }
        }

        // 7. Free-model 429/503 failure triggers strict hard-stop and NEVER substitutes a paid model.
        XCTAssertEqual(
            gate.handleUpstreamHTTPFailure(statusCode: 429, isFreeModel: true),
            .hardStopFreeModelBusyOrExhausted(statusCode: 429)
        )
        XCTAssertEqual(
            gate.handleUpstreamHTTPFailure(statusCode: 503, isFreeModel: true),
            .hardStopFreeModelBusyOrExhausted(statusCode: 503)
        )
    }

    func testTN3193CompactOnDeviceBudgetNeverExceeds4096Tokens() {
        let clamped = TN3193TokenBudget.clampForOnDevice(
            requestedTier0: 500,
            requestedInstructions: 4_000,
            requestedPassages: 16_000,
            requestedPromptAndHistory: 8_000
        )
        XCTAssertLessThanOrEqual(clamped.totalPlannedTokens, TN3193TokenBudget.hardOnDeviceSessionLimit)
        XCTAssertTrue(clamped.didTruncateInstructions)
        XCTAssertEqual(ClassificationScheme.allCases.count, 4)
    }
}
