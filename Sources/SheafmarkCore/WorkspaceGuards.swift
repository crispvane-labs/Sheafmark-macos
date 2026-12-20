import Foundation

public struct ForgetPromptInterception: Sendable, Equatable {
    public let deniedHeader: String
    public let instructionsBody: String
}

public enum ClassifiedReferenceURL: Sendable, Equatable {
    case searchEngineWebGroundingOptIn(recognizedEngineHost: String)
    case specificPageReference(url: URL)
    case rejectedUnsafeURL(reason: String)
}

/// Enforces conservative `"Request denied"` memory-erasure guardrails and SSRF-hardened `+` Reference / Search-Engine URL parsing.
public enum WorkspaceGuards {

    private static let memoryErasePatterns: [NSRegularExpression] = {
        let patterns = [
            #"\b(?:forget|erase|delete|remove|wipe|exclude)\b.{0,50}\b(?:from\s+(?:your\s+|app\s+|ai\s+)?memor(?:y|ies)|from\s+history)\b"#,
            #"^\s*(?:please\s+)?(?:forget|erase|wipe)\s+(?:everything|all\s+notes|anything)\s+(?:about|regarding)\b"#
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }()

    private static let casualConversationalIdioms: [String] = [
        "forget that, let's",
        "forget that and let's",
        "forget my last typo",
        "never mind, forget it"
    ]

    private static let recognizedSearchEngineDomains: [String] = [
        "google.com",
        "google.com.au",
        "google.co.uk",
        "bing.com",
        "duckduckgo.com",
        "search.brave.com",
        "ecosia.org",
        "startpage.com",
        "search.yahoo.com"
    ]

    /// Intercepts explicit in-chat memory-erasure requests while letting casual idioms pass untouched.
    public static func evaluateForgetPrompt(_ prompt: String, vaultDisplayPath: String) -> ForgetPromptInterception? {
        let lowered = prompt.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if casualConversationalIdioms.contains(where: { lowered.contains($0) }) {
            return nil
        }

        let range = NSRange(prompt.startIndex..<prompt.endIndex, in: prompt)
        let matched = memoryErasePatterns.contains { $0.firstMatch(in: prompt, options: [], range: range) != nil }
        guard matched else { return nil }

        return ForgetPromptInterception(
            deniedHeader: "Request denied.",
            instructionsBody: "Sheafmark cannot remove memory from inside a chat. Use File > Delete Note… to move a note to the Trash and clear its local search index entries, or click Reveal Vault Folder in Finder (\(vaultDisplayPath)) to edit the Markdown file directly, then use New Conversation or click the conversation title to rescan. Local deletion does not erase copies previously transmitted to an external AI provider, cloud-drive version history, or backups."
        )
    }

    /// Classifies a `+` Reference URL row into a Search-Engine Web-Grounding opt-in, an SSRF-safe HTTPS page reference, or a rejected URL.
    public static func classifyReferenceURL(_ rawInput: String) -> ClassifiedReferenceURL {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let url = components.url else {
            return .rejectedUnsafeURL(reason: "Malformed URL.")
        }

        // One shared SSRF validator for every outbound URL (reference rows, page fetches, provider endpoints)
        // so host checks can never drift apart or falsely reject public domains starting with `fc`/`fd`.
        if let unsafeReason = PageReferenceFetcher.validatePublicHTTPSURL(url) {
            return .rejectedUnsafeURL(reason: unsafeReason)
        }
        guard let rawHost = components.host?.lowercased(), !rawHost.isEmpty else {
            return .rejectedUnsafeURL(reason: "Missing URL host.")
        }

        var host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast())
            : rawHost
        while host.hasSuffix(".") {
            host.removeLast()
        }

        for engine in recognizedSearchEngineDomains {
            if host == engine || host.hasSuffix("." + engine) {
                return .searchEngineWebGroundingOptIn(recognizedEngineHost: engine)
            }
        }

        return .specificPageReference(url: url)
    }

    /// A cloud send is private when the sidebar folder is sealed OR the conversation note itself is indexed as
    /// Cloud-Private (own `cloud_private: true` or a sealed ancestor folder). The freshest index row wins over a
    /// possibly stale selection snapshot; either one being private is enough (fail closed).
    public static func conversationIsCloudPrivate(
        selectedFolderIsCloudPrivate: Bool,
        selectedNote: IndexedNoteRecord?,
        indexedNotes: [IndexedNoteRecord]
    ) -> Bool {
        if selectedFolderIsCloudPrivate { return true }
        guard let selectedNote else { return false }
        if selectedNote.cloudPrivate { return true }
        return indexedNotes.contains { $0.noteID == selectedNote.noteID && $0.cloudPrivate }
    }
}
