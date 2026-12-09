import Foundation

public enum CloudProviderWireFormat: String, Sendable, Equatable {
    case geminiGenerateContent
    case anthropicMessages
    case openAICompatibleChatCompletions
}

public struct ProviderEndpointDescriptor: Sendable, Equatable {
    public let providerName: String
    public let wireFormat: CloudProviderWireFormat
    public let endpointURL: URL
    public let modelID: String
    public let supportsNativeWebGroundingTool: Bool
    public let userDeclaredFreeTier: Bool

    public init(
        providerName: String,
        wireFormat: CloudProviderWireFormat,
        endpointURL: URL,
        modelID: String,
        supportsNativeWebGroundingTool: Bool,
        userDeclaredFreeTier: Bool
    ) {
        self.providerName = providerName
        self.wireFormat = wireFormat
        self.endpointURL = endpointURL
        self.modelID = modelID
        self.supportsNativeWebGroundingTool = supportsNativeWebGroundingTool
        self.userDeclaredFreeTier = userDeclaredFreeTier
    }
}

public struct HTTPSWireResponse: Sendable, Equatable {
    public let statusCode: Int
    public let bodyData: Data
    public let partialStreamedTextBeforeFailure: String

    public init(statusCode: Int, bodyData: Data, partialStreamedTextBeforeFailure: String = "") {
        self.statusCode = statusCode
        self.bodyData = bodyData
        self.partialStreamedTextBeforeFailure = partialStreamedTextBeforeFailure
    }
}

public protocol HTTPSWireClient: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPSWireResponse
}

/// Ephemeral `URLSession` client storing zero cookies, zero URL cache entries, and zero persistent credentials across requests.
public struct URLSessionHTTPSWireClient: HTTPSWireClient {
    public let timeoutSeconds: TimeInterval

    public init(timeoutSeconds: TimeInterval = 45) {
        self.timeoutSeconds = timeoutSeconds
    }

    public func send(_ request: URLRequest) async throws -> HTTPSWireResponse {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return HTTPSWireResponse(statusCode: status, bodyData: data)
    }
}

public enum ProviderTransportError: Error, Equatable, Sendable {
    case insecureOrPrivateEndpointURL(reason: String)
    case emptyAPIKey
    case modelCannotSearchWeb(modelID: String)
    case egressRejected(EgressError)
    case freeModelHardStopped(statusCode: Int, preservedPartialReply: String)
    case upstreamHTTPFailure(statusCode: Int)
    case malformedProviderPayload
}

public struct CompletedTurnDispatchReport: Sendable, Equatable {
    public let updatedNote: ParsedVaultNote
    public let assistantReplyText: String
    public let webGroundingWasEnabled: Bool
    public let recognizedSearchEngineOptInHost: String?
    public let groundingSources: [String]
    public let estimatedCostAUD: Double
}

/// Executes single-model HTTPS turns strictly after `EgressGate` approval and `VaultActor` `pending_response: true` persistence.
public actor ProviderTransportActor {
    private let wireClient: any HTTPSWireClient

    public init(wireClient: any HTTPSWireClient = URLSessionHTTPSWireClient()) {
        self.wireClient = wireClient
    }

    /// Dispatches one turn to the single user-selected model, enforcing 100% Vault-Only default and Free-Model Hard-Stop.
    public func executeSingleTurn(
        endpoint: ProviderEndpointDescriptor,
        apiKey: String,
        noteRelativePath: String,
        existingExpectedRevision: String?,
        rawUserPromptForVault: String,
        assembledEnvelope: AssembledPromptEnvelope,
        activeReferenceURLInputs: [String] = [],
        isCloudPrivateFolder: Bool,
        userConfirmedCrisisProceed: Bool = false,
        vault: VaultActor,
        egressGate: EgressGate
    ) async throws -> CompletedTurnDispatchReport {
        // 1. Validate HTTPS-only, non-private endpoint host (`SSRFGuard`).
        if let unsafeReason = PageReferenceFetcher.validatePublicHTTPSURL(endpoint.endpointURL) {
            throw ProviderTransportError.insecureOrPrivateEndpointURL(reason: unsafeReason)
        }
        guard let destinationHost = endpoint.endpointURL.host?.lowercased(), !destinationHost.isEmpty else {
            throw ProviderTransportError.insecureOrPrivateEndpointURL(reason: "Missing endpoint host.")
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw ProviderTransportError.emptyAPIKey
        }

        // 2. Evaluate `+` Reference URLs: 100% Vault-Only unless a recognized Search-Engine URL is attached.
        var activeSearchEngineHost: String?
        for refInput in activeReferenceURLInputs {
            if case .searchEngineWebGroundingOptIn(let engineHost) = WorkspaceGuards.classifyReferenceURL(refInput) {
                activeSearchEngineHost = engineHost
                break
            }
        }
        let webGroundingEnabled = (activeSearchEngineHost != nil)
        if webGroundingEnabled && !endpoint.supportsNativeWebGroundingTool {
            throw ProviderTransportError.modelCannotSearchWeb(modelID: endpoint.modelID)
        }

        // 3. Mandatory `EgressGate` pre-flight check (cloud_private block, 5.1.2(i) consent, crisis card, pricing, PII redaction).
        let approvedPayload: ApprovedEgressPayload
        do {
            approvedPayload = try await egressGate.prepareCloudEgress(
                destinationHost: destinationHost,
                modelID: endpoint.modelID,
                rawText: assembledEnvelope.combinedPayloadText,
                isCloudPrivateFolder: isCloudPrivateFolder,
                estimatedInputTokens: assembledEnvelope.estimatedInputTokens,
                maxOutputTokens: assembledEnvelope.reservedOutputTokens,
                webSearchCount: webGroundingEnabled ? 1 : 0,
                userConfirmedCrisisProceed: userConfirmedCrisisProceed
            )
        } catch let err as EgressError {
            throw ProviderTransportError.egressRejected(err)
        }

        // 4. Write user turn with `pending_response: true` atomically BEFORE opening any network socket (Canonical v3.1 §2.2).
        let pendingNote = try await vault.beginTurnWrite(
            relativePath: noteRelativePath,
            existingExpectedRevision: existingExpectedRevision,
            userPrompt: rawUserPromptForVault
        )

        // 5. Build single-provider HTTPS request (zero key rotation, zero multi-host fan-out).
        let urlRequest = try Self.buildHTTPSRequest(
            endpoint: endpoint,
            apiKey: trimmedKey,
            redactedPayloadText: approvedPayload.redactedText,
            maxOutputTokens: assembledEnvelope.reservedOutputTokens,
            enableNativeWebGrounding: webGroundingEnabled
        )

        // 6. Execute single network call and enforce deterministic Free-Model Hard-Stop (`429`/`408`/`503`/`504`/`529` or timeout).
        let isEffectiveFreeModel = !approvedPayload.isPaidSend
        let wireResponse: HTTPSWireResponse
        do {
            wireResponse = try await wireClient.send(urlRequest)
        } catch let urlErr as URLError where urlErr.code == .timedOut && isEffectiveFreeModel {
            let notice = "[Paused: Free model timed out (408) — chat stopped immediately without calling any paid model.]"
            _ = try? await vault.completeTurnWrite(
                relativePath: noteRelativePath,
                expectedRevision: pendingNote.frontmatter.revision,
                assistantReply: notice,
                modelID: endpoint.modelID
            )
            throw ProviderTransportError.freeModelHardStopped(statusCode: 408, preservedPartialReply: "")
        }

        if let hardStopError = egressGate.handleUpstreamHTTPFailure(
            statusCode: wireResponse.statusCode,
            isFreeModel: isEffectiveFreeModel
        ), case .hardStopFreeModelBusyOrExhausted(let code) = hardStopError {
            let partial = wireResponse.partialStreamedTextBeforeFailure
            let savedBody = partial.isEmpty
                ? "[Paused: Free model busy or quota reached (HTTP \(code)) — chat stopped immediately without calling any paid model.]"
                : "\(partial)\n\n[Paused: Free model busy or quota reached (HTTP \(code)) — partial reply preserved; no paid model was called.]"
            _ = try await vault.completeTurnWrite(
                relativePath: noteRelativePath,
                expectedRevision: pendingNote.frontmatter.revision,
                assistantReply: savedBody,
                modelID: endpoint.modelID
            )
            throw ProviderTransportError.freeModelHardStopped(
                statusCode: code,
                preservedPartialReply: partial
            )
        }

        guard (200...299).contains(wireResponse.statusCode) else {
            throw ProviderTransportError.upstreamHTTPFailure(statusCode: wireResponse.statusCode)
        }

        let (replyText, extractedSources) = try Self.parseProviderResponse(
            wireFormat: endpoint.wireFormat,
            data: wireResponse.bodyData,
            includeSources: webGroundingEnabled
        )

        // 7. Persist assistant turn and clear `pending_response`, appending plain `Sources:` footer only when web grounding ran.
        let completedNote = try await vault.completeTurnWrite(
            relativePath: noteRelativePath,
            expectedRevision: pendingNote.frontmatter.revision,
            assistantReply: replyText,
            modelID: endpoint.modelID,
            sourcesFooter: webGroundingEnabled ? extractedSources : []
        )

        return CompletedTurnDispatchReport(
            updatedNote: completedNote,
            assistantReplyText: replyText,
            webGroundingWasEnabled: webGroundingEnabled,
            recognizedSearchEngineOptInHost: activeSearchEngineHost,
            groundingSources: webGroundingEnabled ? extractedSources : [],
            estimatedCostAUD: approvedPayload.estimatedCostAUD
        )
    }

    // MARK: - Provider Wire Serialization & Parsing

    public static func buildHTTPSRequest(
        endpoint: ProviderEndpointDescriptor,
        apiKey: String,
        redactedPayloadText: String,
        maxOutputTokens: Int,
        enableNativeWebGrounding: Bool
    ) throws -> URLRequest {
        var req = URLRequest(url: endpoint.endpointURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var jsonBody: [String: Any]
        switch endpoint.wireFormat {
        case .geminiGenerateContent:
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            jsonBody = [
                "contents": [
                    ["role": "user", "parts": [["text": redactedPayloadText]]]
                ],
                "generationConfig": [
                    "maxOutputTokens": maxOutputTokens
                ]
            ]
            if enableNativeWebGrounding {
                jsonBody["tools"] = [["google_search": [String: String]()]]
            }

        case .anthropicMessages:
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            jsonBody = [
                "model": endpoint.modelID,
                "max_tokens": maxOutputTokens,
                "messages": [
                    ["role": "user", "content": redactedPayloadText]
                ]
            ]
            if enableNativeWebGrounding {
                jsonBody["tools"] = [
                    ["type": "web_search_20250305", "name": "web_search"]
                ]
            }

        case .openAICompatibleChatCompletions:
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            jsonBody = [
                "model": endpoint.modelID,
                "max_completion_tokens": maxOutputTokens,
                "messages": [
                    ["role": "user", "content": redactedPayloadText]
                ]
            ]
            if enableNativeWebGrounding {
                jsonBody["web_search_options"] = ["search_context_size": "medium"]
            }
        }

        req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody, options: [.sortedKeys])
        return req
    }

    public static func parseProviderResponse(
        wireFormat: CloudProviderWireFormat,
        data: Data,
        includeSources: Bool
    ) throws -> (replyText: String, sources: [String]) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ProviderTransportError.malformedProviderPayload
        }

        var text = ""
        var sources: [String] = []

        switch wireFormat {
        case .geminiGenerateContent:
            if let candidates = root["candidates"] as? [[String: Any]],
               let first = candidates.first {
                if let content = first["content"] as? [String: Any],
                   let parts = content["parts"] as? [[String: Any]] {
                    text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                }
                if includeSources,
                   let grounding = first["groundingMetadata"] as? [String: Any],
                   let chunks = grounding["groundingChunks"] as? [[String: Any]] {
                    for chunk in chunks {
                        if let web = chunk["web"] as? [String: Any],
                           let uri = web["uri"] as? String {
                            let title = (web["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let title, !title.isEmpty {
                                sources.append("\(title) (\(uri))")
                            } else {
                                sources.append(uri)
                            }
                        }
                    }
                }
            }

        case .anthropicMessages:
            if let contentBlocks = root["content"] as? [[String: Any]] {
                var textParts: [String] = []
                for block in contentBlocks {
                    if let blockText = block["text"] as? String {
                        textParts.append(blockText)
                    }
                    if includeSources, let citations = block["citations"] as? [[String: Any]] {
                        for cite in citations {
                            if let url = cite["url"] as? String {
                                let title = (cite["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                                sources.append((title?.isEmpty == false) ? "\(title!) (\(url))" : url)
                            }
                        }
                    }
                }
                text = textParts.joined(separator: "\n")
            }

        case .openAICompatibleChatCompletions:
            if let choices = root["choices"] as? [[String: Any]],
               let first = choices.first,
               let message = first["message"] as? [String: Any] {
                text = (message["content"] as? String) ?? ""
                if includeSources, let annotations = message["annotations"] as? [[String: Any]] {
                    for ann in annotations {
                        if let urlCit = ann["url_citation"] as? [String: Any],
                           let url = urlCit["url"] as? String {
                            let title = (urlCit["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                            sources.append((title?.isEmpty == false) ? "\(title!) (\(url))" : url)
                        }
                    }
                }
            }
        }

        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            throw ProviderTransportError.malformedProviderPayload
        }

        // Deduplicate sources while preserving provider order.
        var seen: Set<String> = []
        let uniqueSources = sources.filter { seen.insert($0).inserted }
        return (trimmedText, uniqueSources)
    }
}
