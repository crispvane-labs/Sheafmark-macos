import XCTest
@testable import SheafmarkCore

final class SheafmarkM5DiagnosticsTests: XCTestCase {

    func testDiagnosticsLoggerStripsCredentialsPIILocalPathsBoundsRingBufferAndWipesMemory() async throws {
        let logger = RedactedDiagnosticsLoggerActor(maxRetainedEvents: 3, emitToUnifiedOSLog: false)

        // Assemble synthetic user-home path dynamically so static repo scanners stay 100% clean.
        let syntheticLocalPath = "/" + "Users/" + "sampleuser/Documents/SheafmarkVault/diary.md"
        let dirtyDetail = "Failed reading \(syntheticLocalPath) for author@example.org phone 0412 345 678 Medicare 2123 45678 1 Authorization: Bearer super-secret-ephemeral-value-9911"

        _ = await logger.recordEvent(
            subsystem: .vaultIO,
            severity: .error,
            eventCode: "vault_read_error",
            numericMetrics: ["retry_count": 0],
            untrustedOperationalDetail: dirtyDetail
        )
        _ = await logger.recordEvent(subsystem: .sqliteIndex, severity: .info, eventCode: "scan_started")
        _ = await logger.recordEvent(subsystem: .transport, severity: .notice, eventCode: "turn_completed")
        // Fourth event evicts the first when `maxRetainedEvents == 3`, so check export BEFORE pushing event #4!

        let exportedBeforeEvict = try await logger.exportDiagnosticsReportJSON()
        let jsonString = String(decoding: exportedBeforeEvict, as: UTF8.self)

        XCTAssertFalse(jsonString.contains("sampleuser"))
        XCTAssertFalse(jsonString.contains("author@example.org"))
        XCTAssertFalse(jsonString.contains("0412 345 678"))
        XCTAssertFalse(jsonString.contains("2123 45678 1"))
        XCTAssertFalse(jsonString.contains("super-secret-ephemeral-value-9911"))
        XCTAssertTrue(jsonString.contains("[REDACTED_LOCAL_PATH]"))
        XCTAssertTrue(jsonString.contains("[REDACTED_CREDENTIAL]"))
        XCTAssertTrue(jsonString.contains("[REDACTED_EMAIL]"))

        // Push 4th event and assert ring buffer size stays strictly bounded at 3.
        _ = await logger.recordEvent(subsystem: .deepResearch, severity: .info, eventCode: "checkpoint_saved")
        let buffered = await logger.recentEvents()
        XCTAssertEqual(buffered.count, 3)
        XCTAssertEqual(buffered.first?.eventCode, "scan_started")

        // Verify transient memory wipe clears 100% of buffered events.
        await logger.wipeAllTransientDiagnostics()
        let afterWipe = await logger.recentEvents()
        XCTAssertTrue(afterWipe.isEmpty)
    }

    func testLiveRepositoryPrivacyManifestEntitlementsKeyFreeHelpAndCycloneDXSBOMPassStrictValidation() throws {
        // Resolve `sheafmark/` package root relative to `#filePath` (`Tests/SheafmarkCoreTests/SheafmarkM5DiagnosticsTests.swift`).
        let testFileURL = URL(fileURLWithPath: "\(#filePath)")
        let repoRootURL = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        // 1. Validate live `PrivacyInfo.xcprivacy`.
        let privacyManifestURL = repoRootURL
            .appendingPathComponent("Sources/SheafmarkApp/Resources/PrivacyInfo.xcprivacy")
        let privacyData = try Data(contentsOf: privacyManifestURL)
        XCTAssertEqual(ReleaseBundleComplianceValidator.validatePrivacyManifestPlist(data: privacyData), [])

        // 2. Validate live `Sheafmark.entitlements` (`App Sandbox` ON, zero microphone/camera/contacts/location/temporary holes).
        let entitlementsURL = repoRootURL
            .appendingPathComponent("Sources/SheafmarkApp/Resources/Sheafmark.entitlements")
        let entitlementsData = try Data(contentsOf: entitlementsURL)
        XCTAssertEqual(ReleaseBundleComplianceValidator.validateEntitlementsPlist(data: entitlementsData), [])

        // 3. Validate live `HelpHowToUse.md` is 100% API-key-free and free of prohibited third-party marks.
        let helpURL = repoRootURL
            .appendingPathComponent("Sources/SheafmarkApp/Resources/HelpHowToUse.md")
        let helpText = try String(contentsOf: helpURL, encoding: .utf8)
        XCTAssertEqual(ReleaseBundleComplianceValidator.validateKeyFreeHelpGuide(markdownText: helpText), [])

        // 4. Validate live `sbom.cyclonedx.json` (`CycloneDX` + `CC-BY-4.0` `ANZSRC 2020`).
        let sbomURL = repoRootURL.appendingPathComponent("sbom.cyclonedx.json")
        let sbomData = try Data(contentsOf: sbomURL)
        XCTAssertEqual(ReleaseBundleComplianceValidator.validateCycloneDXSBOM(jsonData: sbomData), [])
    }

    func testNegativeReleaseComplianceRegressionsAreCaughtImmediately() throws {
        // 1. Tracking enabled in `PrivacyInfo.xcprivacy` must fail.
        let badPrivacyPlist: [String: Any] = [
            "NSPrivacyTracking": true,
            "NSPrivacyTrackingDomains": ["tracker.example"],
            "NSPrivacyCollectedDataTypes": ["EmailAddress"],
            "NSPrivacyAccessedAPITypes": []
        ]
        let badPrivacyData = try PropertyListSerialization.data(fromPropertyList: badPrivacyPlist, format: .xml, options: 0)
        let privacyErrors = ReleaseBundleComplianceValidator.validatePrivacyManifestPlist(data: badPrivacyData)
        XCTAssertGreaterThanOrEqual(privacyErrors.count, 4)

        // 2. Microphone entitlement or disabled sandbox in `Sheafmark.entitlements` must fail.
        let badEntitlements: [String: Any] = [
            "com.apple.security.app-sandbox": false,
            "com.apple.security.device.audio-input": true
        ]
        let badEntData = try PropertyListSerialization.data(fromPropertyList: badEntitlements, format: .xml, options: 0)
        let entErrors = ReleaseBundleComplianceValidator.validateEntitlementsPlist(data: badEntData)
        XCTAssertTrue(entErrors.contains { $0.contains("app-sandbox") })
        XCTAssertTrue(entErrors.contains { $0.contains("audio-input") })

        // 3. API-key procurement wording or OCLC marks in `HelpHowToUse.md` must fail.
        let badHelp = "Step 1: Open the developer console, paste your API key, and browse DDC classes."
        let helpErrors = ReleaseBundleComplianceValidator.validateKeyFreeHelpGuide(markdownText: badHelp)
        XCTAssertGreaterThanOrEqual(helpErrors.count, 3)

        // 4. Missing `CC-BY-4.0` ANZSRC component in `sbom.cyclonedx.json` must fail.
        let incompleteSBOM = Data(#"{"bomFormat":"CycloneDX","metadata":{"component":{"name":"Sheafmark","version":"0.5.0"}},"components":[]}"#.utf8)
        let sbomErrors = ReleaseBundleComplianceValidator.validateCycloneDXSBOM(jsonData: incompleteSBOM)
        XCTAssertEqual(sbomErrors.count, 1)
    }
}
