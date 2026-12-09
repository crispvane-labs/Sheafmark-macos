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
            instructionsBody: "Sheafmark cannot remove memory from inside a chat. Use File > Delete Note… to move a note to the Trash and clear its local search index entries, or click Reveal Vault Folder in Finder (\(vaultDisplayPath)) to edit the Markdown file directly, then press Cmd+N or click the conversation title to rescan. Local deletion does not erase copies previously transmitted to an external AI provider, cloud-drive version history, or backups."
        )
    }

    /// Classifies a `+` Reference URL row into a Search-Engine Web-Grounding opt-in, an SSRF-safe HTTPS page reference, or a rejected URL.
    public static func classifyReferenceURL(_ rawInput: String) -> ClassifiedReferenceURL {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let url = components.url else {
            return .rejectedUnsafeURL(reason: "Malformed URL.")
        }

        guard components.scheme?.lowercased() == "https" else {
            return .rejectedUnsafeURL(reason: "Only https:// URLs are permitted.")
        }
        if components.user != nil || components.password != nil {
            return .rejectedUnsafeURL(reason: "URLs with embedded credentials are refused.")
        }
        guard let rawHost = components.host?.lowercased(), !rawHost.isEmpty else {
            return .rejectedUnsafeURL(reason: "Missing URL host.")
        }

        let host = rawHost.hasPrefix("[") && rawHost.hasSuffix("]")
            ? String(rawHost.dropFirst().dropLast())
            : rawHost

        if isPrivateOrLoopbackHost(host) {
            return .rejectedUnsafeURL(reason: "Loopback, link-local, and private-network hosts are refused.")
        }

        for engine in recognizedSearchEngineDomains {
            if host == engine || host.hasSuffix("." + engine) {
                return .searchEngineWebGroundingOptIn(recognizedEngineHost: engine)
            }
        }

        return .specificPageReference(url: url)
    }

    private static func isPrivateOrLoopbackHost(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal") {
            return true
        }
        if host == "::1" || host == "0:0:0:0:0:0:0:1" || host == "::" ||
           host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
            return true
        }

        let parts = host.split(separator: ".")
        if parts.count == 4, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]), let d = Int(parts[3]),
           (0...255).contains(a), (0...255).contains(b), (0...255).contains(c), (0...255).contains(d) {
            if a == 0 || a == 10 || a == 127 { return true }
            if a == 169 && b == 254 { return true }
            if a == 172 && (16...31).contains(b) { return true }
            if a == 192 && b == 168 { return true }
            if a == 100 && (64...127).contains(b) { return true }
        }
        return false
    }
}
