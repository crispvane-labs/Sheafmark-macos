import XCTest
@testable import SheafmarkCore

private actor RecordingMockWireClient: HTTPSWireClient {
    var recordedRequests: [URLRequest] = []
    var stubbedResponse: Result<HTTPSWireResponse, Error>
    var onSendInspection: (@Sendable () async throws -> Void)?

    init(
        stubbedResponse: Result<HTTPSWireResponse, Error>,
        onSendInspection: (@Sendable () async throws -> Void)? = nil
    ) {
        self.stubbedResponse = stubbedResponse
        self.onSendInspection = onSendInspection
    }

    func send(_ request: URLRequest) async throws -> HTTPSWireResponse {
        recordedRequests.append(request)
        if let hook = onSendInspection {
            try await hook()
        }
        return try stubbedResponse.get()
    }

    func requestCount() -> Int {
        recordedRequests.count
    }

    func firstRequest() -> URLRequest? {
        recordedRequests.first
    }
}

private actor StubSingleHopPageTransport: PageHTTPFetchTransport {
    var responsesByURL: [String: RawPageHTTPResponse]
    var visitedURLs: [String] = []

    init(responsesByURL: [String: RawPageHTTPResponse]) {
        self.responsesByURL = responsesByURL
    }

    func fetchSingleHop(url: URL, timeoutSeconds: TimeInterval, maxBytes: Int) async throws -> RawPageHTTPResponse {
        visitedURLs.append(url.absoluteString)
        guard let resp = responsesByURL[url.absoluteString] else {
            return RawPageHTTPResponse(statusCode: 404, bodyData: Data())
        }
        return resp
    }

    func visited() -> [String] {
        visitedURLs
    }
}

final class SheafmarkM4TransportTests: XCTestCase {

    func testVaultOnlyDefaultContactsOnlyModelHostPersistsPendingResponseBeforeSocketAndOmitsWebTools() async throws {
        let vaultRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m4a-vault-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: vaultRoot) }

        let vault = VaultActor(vaultRootURL: vaultRoot)
        let notePath = "Projects/Writing/2026-12-09_104500Z_essay.md"

        let geminiJSON = """
        {
          "candidates": [
            {
              "content": {
                "parts": [{"text": "Clean literary outline with zero web search calls."}]
              }
            }
          ]
        }
        """

        // Inspect disk inside `wireClient.send` to prove `pending_response: true` was written BEFORE the socket call completed!
        let mockClient = RecordingMockWireClient(
            stubbedResponse: .success(HTTPSWireResponse(statusCode: 200, bodyData: Data(geminiJSON.utf8))),
            onSendInspection: {
                let midFlightNote = try await vault.readNote(relativePath: notePath)
                XCTAssertTrue(midFlightNote.frontmatter.pendingResponse)
                XCTAssertTrue(midFlightNote.body.contains("Draft three opening sentences"))
            }
        )

        let gate = EgressGate(
            priceTable: [ModelPricingRow(modelID: "gemini-flash-free-tier", inputUSDPerMillion: 0, outputUSDPerMillion: 0)],
            explicitFreeModelAllowlist: ["gemini-flash-free-tier"],
            redactPersonalNames: false
        )
        await gate.grantConsent(forHost: "generativelanguage.googleapis.com")

        let envelope = try ContextAssembler.assemble(
            mode: .cloudCacheStable(),
            cascade: CustomInstructionCascade(conversationInstructions: "Be concise."),
            userPrompt: "Draft three opening sentences for reader@example.org."
        )

        let endpoint = ProviderEndpointDescriptor(
            providerName: "Gemini",
            wireFormat: .geminiGenerateContent,
            endpointURL: try XCTUnwrap(URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-flash:generateContent")),
            modelID: "gemini-flash-free-tier",
            supportsNativeWebGroundingTool: true,
            userDeclaredFreeTier: true
        )

        let transport = ProviderTransportActor(wireClient: mockClient)
        let report = try await transport.executeSingleTurn(
            endpoint: endpoint,
            apiKey: "user-entered-ephemeral-test-credential",
            noteRelativePath: notePath,
            existingExpectedRevision: nil,
            rawUserPromptForVault: "Draft three opening sentences.",
            assembledEnvelope: envelope,
            activeReferenceURLInputs: [],
            isCloudPrivateFolder: false,
            vault: vault,
            egressGate: gate
        )

        let count = await mockClient.requestCount()
        XCTAssertEqual(count, 1)
        XCTAssertFalse(report.webGroundingWasEnabled)
        XCTAssertTrue(report.groundingSources.isEmpty)
        XCTAssertFalse(report.updatedNote.frontmatter.pendingResponse)
        XCTAssertTrue(report.updatedNote.frontmatter.aiGeneratedContent)
        XCTAssertFalse(report.updatedNote.body.contains("Sources:"))

        // Verify wire payload redacted the email and did NOT attach `"google_search"` tools in Vault-Only mode.
        let rawFirstReq = await mockClient.firstRequest()
        let sentRequest = try XCTUnwrap(rawFirstReq)
        XCTAssertEqual(sentRequest.url?.host, "generativelanguage.googleapis.com")
        let sentBody = String(decoding: sentRequest.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(sentBody.contains("[REDACTED_EMAIL]"))
        XCTAssertFalse(sentBody.contains("google_search"))
    }

    func testSearchEngineURLActivatesProviderWebToolAppendsPlainSourcesAndBlocksUnsupportedModels() async throws {
        let vaultRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m4a-web-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: vaultRoot) }

        let vault = VaultActor(vaultRootURL: vaultRoot)
        let gate = EgressGate(
            priceTable: [
                ModelPricingRow(
                    modelID: "claude-sonnet-paid",
                    inputUSDPerMillion: 3.0,
                    outputUSDPerMillion: 15.0,
                    perSearchUSD: 0.01
                )
            ],
            redactPersonalNames: false
        )
        await gate.grantConsent(forHost: "api.anthropic.com")

        let envelope = try ContextAssembler.assemble(
            mode: .cloudCacheStable(),
            cascade: CustomInstructionCascade(),
            userPrompt: "Find recent Australian literary archive catalogues."
        )

        // 1. Model without native web-search tool must block dispatch immediately when `+` search-engine URL is present.
        let nonWebEndpoint = ProviderEndpointDescriptor(
            providerName: "Anthropic",
            wireFormat: .anthropicMessages,
            endpointURL: try XCTUnwrap(URL(string: "https://api.anthropic.com/v1/messages")),
            modelID: "claude-sonnet-paid",
            supportsNativeWebGroundingTool: false,
            userDeclaredFreeTier: false
        )
        let unusedMock = RecordingMockWireClient(
            stubbedResponse: .success(HTTPSWireResponse(statusCode: 200, bodyData: Data()))
        )
        let transportBlocked = ProviderTransportActor(wireClient: unusedMock)
        do {
            _ = try await transportBlocked.executeSingleTurn(
                endpoint: nonWebEndpoint,
                apiKey: "user-entered-ephemeral-test-credential",
                noteRelativePath: "Inbox/blocked.md",
                existingExpectedRevision: nil,
                rawUserPromptForVault: "Find recent Australian literary archive catalogues.",
                assembledEnvelope: envelope,
                activeReferenceURLInputs: ["https://www.google.com/"],
                isCloudPrivateFolder: false,
                vault: vault,
                egressGate: gate
            )
            XCTFail("Expected modelCannotSearchWeb")
        } catch let err as ProviderTransportError {
            XCTAssertEqual(err, .modelCannotSearchWeb(modelID: "claude-sonnet-paid"))
        }
        let blockedRequests = await unusedMock.requestCount()
        XCTAssertEqual(blockedRequests, 0)

        // 2. Model WITH native web-search tool sends provider tool flag and saves plain `Sources:` footer.
        let anthropicWebJSON = """
        {
          "content": [
            {
              "type": "text",
              "text": "National Library of Australia Trove provides indexed manuscript collections.",
              "citations": [
                {"title": "National Library Catalogues", "url": "https://www.nla.gov.au/collections"}
              ]
            }
          ]
        }
        """
        let webMock = RecordingMockWireClient(
            stubbedResponse: .success(HTTPSWireResponse(statusCode: 200, bodyData: Data(anthropicWebJSON.utf8)))
        )
        let webEndpoint = ProviderEndpointDescriptor(
            providerName: "Anthropic",
            wireFormat: .anthropicMessages,
            endpointURL: try XCTUnwrap(URL(string: "https://api.anthropic.com/v1/messages")),
            modelID: "claude-sonnet-paid",
            supportsNativeWebGroundingTool: true,
            userDeclaredFreeTier: false
        )
        let transportWeb = ProviderTransportActor(wireClient: webMock)
        let report = try await transportWeb.executeSingleTurn(
            endpoint: webEndpoint,
            apiKey: "user-entered-ephemeral-test-credential",
            noteRelativePath: "Inbox/web_grounded.md",
            existingExpectedRevision: nil,
            rawUserPromptForVault: "Find recent Australian literary archive catalogues.",
            assembledEnvelope: envelope,
            activeReferenceURLInputs: ["https://www.google.com/"],
            isCloudPrivateFolder: false,
            vault: vault,
            egressGate: gate
        )

        XCTAssertTrue(report.webGroundingWasEnabled)
        XCTAssertEqual(report.recognizedSearchEngineOptInHost, "google.com")
        XCTAssertEqual(report.groundingSources, ["National Library Catalogues (https://www.nla.gov.au/collections)"])
        XCTAssertTrue(report.updatedNote.body.contains("Sources:\n- National Library Catalogues (https://www.nla.gov.au/collections)"))

        let rawWebReq = await webMock.firstRequest()
        let sentReq = try XCTUnwrap(rawWebReq)
        let sentBody = String(decoding: sentReq.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(sentBody.contains("web_search_20250305"))
    }

    func testFreeModel429HardStopPreservesPartialReplyAndNeverCallsAnotherKeyOrPaidModel() async throws {
        let vaultRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheafmark-m4a-hardstop-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: vaultRoot) }

        let vault = VaultActor(vaultRootURL: vaultRoot)
        let gate = EgressGate(
            priceTable: [
                ModelPricingRow(modelID: "gemini-flash-free-tier", inputUSDPerMillion: 0, outputUSDPerMillion: 0),
                ModelPricingRow(modelID: "gemini-pro-paid", inputUSDPerMillion: 1.25, outputUSDPerMillion: 10.0)
            ],
            explicitFreeModelAllowlist: ["gemini-flash-free-tier"],
            redactPersonalNames: false
        )
        await gate.grantConsent(forHost: "generativelanguage.googleapis.com")

        let envelope = try ContextAssembler.assemble(
            mode: .cloudCacheStable(),
            cascade: CustomInstructionCascade(),
            userPrompt: "Summarise essay structure."
        )
        let freeEndpoint = ProviderEndpointDescriptor(
            providerName: "Gemini",
            wireFormat: .geminiGenerateContent,
            endpointURL: try XCTUnwrap(URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-flash:generateContent")),
            modelID: "gemini-flash-free-tier",
            supportsNativeWebGroundingTool: true,
            userDeclaredFreeTier: true
        )

        let rateLimitedMock = RecordingMockWireClient(
            stubbedResponse: .success(
                HTTPSWireResponse(
                    statusCode: 429,
                    bodyData: Data(#"{"error":"rate_limit_exceeded"}"#.utf8),
                    partialStreamedTextBeforeFailure: "Opening paragraph draft before quota exhaustion."
                )
            )
        )

        let transport = ProviderTransportActor(wireClient: rateLimitedMock)
        do {
            _ = try await transport.executeSingleTurn(
                endpoint: freeEndpoint,
                apiKey: "user-entered-ephemeral-test-credential",
                noteRelativePath: "Inbox/rate_limited.md",
                existingExpectedRevision: nil,
                rawUserPromptForVault: "Summarise essay structure.",
                assembledEnvelope: envelope,
                isCloudPrivateFolder: false,
                vault: vault,
                egressGate: gate
            )
            XCTFail("Expected freeModelHardStopped")
        } catch let err as ProviderTransportError {
            XCTAssertEqual(
                err,
                .freeModelHardStopped(
                    statusCode: 429,
                    preservedPartialReply: "Opening paragraph draft before quota exhaustion."
                )
            )
        }

        // Assert strictly ONE HTTP attempt occurred (zero key rotation, zero retry loop, zero paid failover).
        let totalAttempts = await rateLimitedMock.requestCount()
        XCTAssertEqual(totalAttempts, 1)

        // Assert partial text was durably preserved on disk and `pending_response` was cleared cleanly.
        let diskNote = try await vault.readNote(relativePath: "Inbox/rate_limited.md")
        XCTAssertFalse(diskNote.frontmatter.pendingResponse)
        XCTAssertTrue(diskNote.body.contains("Opening paragraph draft before quota exhaustion."))
        XCTAssertTrue(diskNote.body.contains("no paid model was called"))
    }

    func testPageReferenceFetcherBlocksPrivateIPRedirectsStripsScriptsAndRemoteImagesAndWrapsUntrusted() async throws {
        // 1. Direct unsafe schemes and private/metadata IPs rejected before any socket call.
        XCTAssertNotNil(PageReferenceFetcher.validatePublicHTTPSURL(try XCTUnwrap(URL(string: "http://example.com/page"))))
        XCTAssertNotNil(PageReferenceFetcher.validatePublicHTTPSURL(try XCTUnwrap(URL(string: "file:///etc/hosts"))))
        XCTAssertNotNil(PageReferenceFetcher.validatePublicHTTPSURL(try XCTUnwrap(URL(string: "https://127.0.0.1/admin"))))
        XCTAssertNotNil(PageReferenceFetcher.validatePublicHTTPSURL(try XCTUnwrap(URL(string: "https://169.254.169.254/latest/meta-data"))))
        XCTAssertNotNil(PageReferenceFetcher.validatePublicHTTPSURL(try XCTUnwrap(URL(string: "https://[::ffff:192.168.1.5]/router"))))
        XCTAssertNotNil(PageReferenceFetcher.validatePublicHTTPSURL(try XCTUnwrap(URL(string: "https://user:pass@example.com/doc"))))

        // 2. Public HTTPS URL redirecting (`302`) to a private RFC 1918 host (`192.168.1.10`) must be rejected BEFORE touching the private host!
        let redirectTransport = StubSingleHopPageTransport(
            responsesByURL: [
                "https://public-journal.example/article": RawPageHTTPResponse(
                    statusCode: 302,
                    headers: ["location": "https://192.168.1.10/internal-admin"],
                    bodyData: Data()
                )
            ]
        )
        let redirectFetcher = PageReferenceFetcher(transport: redirectTransport)
        do {
            _ = try await redirectFetcher.fetchAndSanitizeReference(
                initialURL: try XCTUnwrap(URL(string: "https://public-journal.example/article"))
            )
            XCTFail("Expected redirectTargetRejectedBySSRFGuard")
        } catch let err as PageReferenceError {
            if case .redirectTargetRejectedBySSRFGuard(let target, _) = err {
                XCTAssertEqual(target, "https://192.168.1.10/internal-admin")
            } else {
                XCTFail("Unexpected error: \(err)")
            }
        }
        let visited = await redirectTransport.visited()
        XCTAssertEqual(visited, ["https://public-journal.example/article"])

        // 3. Valid public HTTPS hop sanitizes `<script>`, `<img>`, and remote Markdown `![](https://...)` beacons into `<untrusted_reference>`.
        let htmlWithScriptsAndTrackingPixels = """
        <html>
          <head><style>body { color: red; }</style><script>stealSecrets();</script></head>
          <body>
            <h1>Archival Literary Essay</h1>
            <img src="https://tracker.example/pixel.gif" />
            <p>Primary manuscript commentary &amp; textual criticism.</p>
            <p>![Tracking Beacon](https://tracker.example/markdown.png)</p>
          </body>
        </html>
        """
        let cleanTransport = StubSingleHopPageTransport(
            responsesByURL: [
                "https://archive-review.example/essay": RawPageHTTPResponse(
                    statusCode: 200,
                    bodyData: Data(htmlWithScriptsAndTrackingPixels.utf8)
                )
            ]
        )
        let cleanFetcher = PageReferenceFetcher(transport: cleanTransport)
        let snapshot = try await cleanFetcher.fetchAndSanitizeReference(
            initialURL: try XCTUnwrap(URL(string: "https://archive-review.example/essay"))
        )

        XCTAssertEqual(snapshot.strippedRemoteImageCount, 2)
        XCTAssertFalse(snapshot.plainExcerptText.contains("stealSecrets"))
        XCTAssertFalse(snapshot.plainExcerptText.contains("https://tracker.example"))
        XCTAssertTrue(snapshot.plainExcerptText.contains("Archival Literary Essay"))
        XCTAssertTrue(snapshot.plainExcerptText.contains("Primary manuscript commentary & textual criticism."))
        XCTAssertTrue(snapshot.wrappedUntrustedBlock.hasPrefix("<untrusted_reference "))
        XCTAssertTrue(snapshot.wrappedUntrustedBlock.hasSuffix("</untrusted_reference>"))
    }
}
