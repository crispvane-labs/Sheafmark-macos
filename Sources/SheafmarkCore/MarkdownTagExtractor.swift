import Foundation

/// Extracts CommonMark-compliant plain-text `#tag` tokens and read-only legacy YAML `tags:` entries
/// following Tockslip's 4 strict lexical disambiguation rules (zero file mutation).
public enum MarkdownTagExtractor {

    /// Extracts normalized (NFKC case-folded), deduplicated tag names (without leading `#`) in stable first-seen order.
    ///
    /// Rules enforced on body `#` tokens:
    /// 1. Boundary Start: `#` must be preceded by start-of-line or whitespace (ignores URL `#section` fragments and `C#`).
    /// 2. Header Exclusion: `#` must be followed immediately by a non-space character (ignores ATX `# Heading`..`###### Heading`).
    /// 3. Identifier Validity: Matches `#[\p{L}_][\p{L}\p{N}_/-]{0,63}` (ignores `#1`, `#42`, `#!/bin/zsh`, and multi-word spaces).
    /// 4. Case-Folded Normalization + Read-Only YAML `tags:` Support: NFKC-lowercased, also reading legacy YAML `tags:` lines.
    public static func extractTags(fromRawMarkdown rawMarkdown: String, body: String? = nil) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []

        func appendNormalized(_ rawTag: String) {
            let trimmed = rawTag
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
            guard isValidTagIdentifier(stripped) else { return }
            let normalized = normalizeTag(stripped)
            if !normalized.isEmpty && seen.insert(normalized).inserted {
                ordered.append(normalized)
            }
        }

        // 1. Read-only legacy YAML frontmatter `tags:` support (inline array, comma-separated, or bullet list).
        for yamlTag in extractYAMLFrontmatterTags(fromRawMarkdown: rawMarkdown) {
            appendNormalized(yamlTag)
        }

        // 2. Strict 4-rule body `#tag` scanning (skipping fenced code blocks so code comments/shebangs never pollute tags).
        let textToScan = body ?? stripYAMLFrontmatter(from: rawMarkdown)
        var inFencedCodeBlock = false
        for rawLine in textToScan.components(separatedBy: .newlines) {
            let trimmedLine = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmedLine.hasPrefix("```") || trimmedLine.hasPrefix("~~~") {
                inFencedCodeBlock.toggle()
                continue
            }
            if inFencedCodeBlock { continue }

            // Rule 2: ATX headings (`# `, `## `, ..., `###### `) are headers, never tags.
            if isATXHeaderLine(trimmedLine) {
                continue
            }

            let chars = Array(rawLine)
            var idx = 0
            while idx < chars.count {
                if chars[idx] == "#" {
                    // Rule 1: Boundary Start — start-of-line or whitespace immediately before `#`.
                    let validBoundary = (idx == 0) || chars[idx - 1].isWhitespace
                    if validBoundary, idx + 1 < chars.count, !chars[idx + 1].isWhitespace {
                        var end = idx + 1
                        while end < chars.count && isAllowedTagBodyChar(chars[end]) {
                            end += 1
                        }
                        // Ensure token isn't immediately followed by a disallowed symbol like `!` in `#!/bin/zsh`
                        // or non-boundary non-punctuation characters.
                        var candidate = String(chars[(idx + 1)..<end])
                        // Strip trailing slash/hyphen if accidentally attached at token edge.
                        while let last = candidate.last, last == "/" {
                            candidate.removeLast()
                        }
                        let terminatedCleanly: Bool
                        if end >= chars.count {
                            terminatedCleanly = true
                        } else {
                            let nextChar = chars[end]
                            terminatedCleanly = nextChar.isWhitespace || isTrailingSentencePunctuation(nextChar)
                        }
                        if terminatedCleanly && isValidTagIdentifier(candidate) {
                            appendNormalized(candidate)
                        }
                        idx = end
                        continue
                    }
                }
                idx += 1
            }
        }

        return ordered
    }

    /// Extracts all ATX Markdown headers (`# `–`###### `) and Line 1 from a note body for `intitle:` / `inheader:` matching.
    public static func extractHeaders(fromBody body: String) -> [String] {
        var headers: [String] = []
        var firstNonEmptyCaptured = false

        for rawLine in body.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if !firstNonEmptyCaptured {
                firstNonEmptyCaptured = true
                let strippedLine1 = stripLeadingATXHashes(trimmed)
                if !strippedLine1.isEmpty {
                    headers.append(strippedLine1)
                }
            }

            if isATXHeaderLine(trimmed) {
                let heading = stripLeadingATXHashes(trimmed)
                if !heading.isEmpty && !headers.contains(heading) {
                    headers.append(heading)
                }
            }
        }
        return headers
    }

    public static func normalizeTag(_ tag: String) -> String {
        let stripped = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
        return stripped.precomposedStringWithCompatibilityMapping.lowercased()
    }

    // MARK: - Private Lexical Helpers

    private static func isValidTagIdentifier(_ candidate: String) -> Bool {
        guard !candidate.isEmpty, candidate.count <= 64 else { return false }
        guard let first = candidate.first else { return false }
        // Rule 3: First character must be a Unicode letter or underscore (rejects `#1`, `#42`, `#-`, `#!/bin/zsh`).
        guard first.isLetter || first == "_" else { return false }
        for ch in candidate {
            if !isAllowedTagBodyChar(ch) {
                return false
            }
        }
        return true
    }

    private static func isAllowedTagBodyChar(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == "/"
    }

    private static func isTrailingSentencePunctuation(_ ch: Character) -> Bool {
        switch ch {
        case ".", ",", ";", ":", "!", "?", ")", "]", "}", "\"", "'", "。", "，", "；", "：", "）", "】":
            return true
        default:
            return false
        }
    }

    private static func isATXHeaderLine(_ trimmed: String) -> Bool {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" {
                hashes += 1
            } else {
                break
            }
        }
        guard (1...6).contains(hashes) else { return false }
        let rest = trimmed.dropFirst(hashes)
        return rest.first == " " || rest.first == "\t"
    }

    private static func stripLeadingATXHashes(_ trimmed: String) -> String {
        guard isATXHeaderLine(trimmed) else { return trimmed }
        return trimmed
            .drop(while: { $0 == "#" })
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
    }

    private static func stripYAMLFrontmatter(from rawMarkdown: String) -> String {
        let normalized = rawMarkdown.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return normalized }
        let remainder = normalized.dropFirst(4)
        guard let closing = remainder.range(of: "\n---\n") else { return normalized }
        return String(remainder[closing.upperBound...])
    }

    private static func extractYAMLFrontmatterTags(fromRawMarkdown rawMarkdown: String) -> [String] {
        let normalized = rawMarkdown.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else { return [] }
        let remainder = normalized.dropFirst(4)
        guard let closing = remainder.range(of: "\n---\n") else { return [] }

        let yamlBlock = String(remainder[..<closing.lowerBound])
        let lines = yamlBlock.components(separatedBy: "\n")
        var out: [String] = []
        var collectingYAMLList = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if collectingYAMLList {
                if trimmed.hasPrefix("- ") {
                    let item = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                    if !item.isEmpty { out.append(item) }
                    continue
                } else if !trimmed.isEmpty {
                    collectingYAMLList = false
                }
            }

            let lowered = trimmed.lowercased()
            if lowered.hasPrefix("tags:") || lowered.hasPrefix("tag:") {
                guard let colonIdx = trimmed.firstIndex(of: ":") else { continue }
                let valuePart = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                if valuePart.isEmpty {
                    collectingYAMLList = true
                } else if valuePart.hasPrefix("[") && valuePart.hasSuffix("]") {
                    let inner = String(valuePart.dropFirst().dropLast())
                    for part in inner.split(separator: ",") {
                        let cleaned = part.trimmingCharacters(in: .whitespaces)
                        if !cleaned.isEmpty { out.append(cleaned) }
                    }
                } else {
                    for part in valuePart.split(whereSeparator: { $0 == "," || $0 == " " }) {
                        let cleaned = String(part).trimmingCharacters(in: .whitespaces)
                        if !cleaned.isEmpty { out.append(cleaned) }
                    }
                }
            }
        }
        return out
    }
}
