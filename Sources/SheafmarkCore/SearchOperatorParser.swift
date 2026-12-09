import Foundation

public struct ParsedSearchQuery: Sendable, Equatable {
    public let rawInput: String
    public let fts5MatchExpression: String?
    public let trigramSubstringQuery: String?
    public let excludedTerms: [String]
    public let titleFilters: [String]
    public let pathFilters: [String]
    public let includedSites: [String]
    public let excludedSites: [String]
    public let fileExtensions: [String]
    public let afterDateISO: String?
    public let beforeDateISO: String?
    public let unsupportedNotices: [String]
}

/// Parses Google-styled Boolean and scoped search operators strictly inside the Vault Search field and explicit `search:` lines.
public enum SearchOperatorParser {

    /// Extracts only explicit `search:` directive lines from prompt or Custom Instruction prose so ordinary hyphens never misfire.
    public static func extractExplicitSearchDirectives(fromProse prose: String) -> [ParsedSearchQuery] {
        var directives: [ParsedSearchQuery] = []
        for rawLine in prose.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("search:") {
                let queryPart = String(trimmed.dropFirst("search:".count)).trimmingCharacters(in: .whitespaces)
                if !queryPart.isEmpty {
                    directives.append(parseSearchField(queryPart))
                }
            }
        }
        return directives
    }

    public static func parseSearchField(_ input: String) -> ParsedSearchQuery {
        let tokens = tokenize(input)
        var ftsParts: [String] = []
        var trigramLiterals: [String] = []
        var excluded: [String] = []
        var titles: [String] = []
        var paths: [String] = []
        var incSites: [String] = []
        var excSites: [String] = []
        var exts: [String] = []
        var afterDate: String?
        var beforeDate: String?
        var notices: [String] = []

        var i = 0
        while i < tokens.count {
            let tok = tokens[i]
            let lower = tok.lowercased()

            // Check `termA AROUND(N) termB`
            if i + 2 < tokens.count, let distance = parseAroundDistance(tokens[i + 1]) {
                let left = stripQuotes(tok)
                let right = stripQuotes(tokens[i + 2])
                ftsParts.append("NEAR(\"\(escapeQuotes(left))\" \"\(escapeQuotes(right))\", \(distance))")
                trigramLiterals.append(left)
                i += 3
                continue
            }

            if tok == "AND" || tok == "OR" || tok == "(" || tok == ")" {
                ftsParts.append(tok)
                i += 1
                continue
            }
            if tok == "|" {
                ftsParts.append("OR")
                i += 1
                continue
            }

            // Unsupported operators reported cleanly per Canonical v3.1.
            if lower.hasPrefix("define:") || lower.hasPrefix("allintitle:") || lower.hasPrefix("allintext:") || lower.hasPrefix("allinurl:") {
                let prefix = tok.split(separator: ":").first.map(String.init) ?? tok
                notices.append("Operator '\(prefix):' is not supported in Vault Search.")
                i += 1
                continue
            }
            if tok.contains("..") && tok.range(of: #"^\d+\.\.\d+$"#, options: .regularExpression) != nil {
                notices.append("Numeric range '\(tok)' is not supported; use after:YYYY-MM-DD or before:YYYY-MM-DD.")
                i += 1
                continue
            }
            if tok.hasPrefix("*") && tok.count > 1 {
                notices.append("Leading wildcard '\(tok)' is not supported; trailing prefix 'term*' is supported.")
                i += 1
                continue
            }

            if lower.hasPrefix("-site:") {
                let val = String(tok.dropFirst("-site:".count))
                if !val.isEmpty { excSites.append(val) }
                i += 1
                continue
            }
            if lower.hasPrefix("site:") {
                let val = String(tok.dropFirst("site:".count))
                if !val.isEmpty { incSites.append(val) }
                i += 1
                continue
            }
            if lower.hasPrefix("intitle:") {
                let val = stripQuotes(String(tok.dropFirst("intitle:".count)))
                if !val.isEmpty { titles.append(val) }
                i += 1
                continue
            }
            if lower.hasPrefix("inpath:") {
                let val = stripQuotes(String(tok.dropFirst("inpath:".count)))
                if !val.isEmpty { paths.append(val) }
                i += 1
                continue
            }
            if lower.hasPrefix("filetype:") {
                let val = String(tok.dropFirst("filetype:".count))
                if !val.isEmpty { exts.append(val) }
                i += 1
                continue
            }
            if lower.hasPrefix("ext:") {
                let val = String(tok.dropFirst("ext:".count))
                if !val.isEmpty { exts.append(val) }
                i += 1
                continue
            }
            if lower.hasPrefix("after:") {
                let val = String(tok.dropFirst("after:".count))
                if isValidISODate(val) {
                    afterDate = val
                } else {
                    notices.append("Invalid date '\(tok)'; expected after:YYYY-MM-DD.")
                }
                i += 1
                continue
            }
            if lower.hasPrefix("before:") {
                let val = String(tok.dropFirst("before:".count))
                if isValidISODate(val) {
                    beforeDate = val
                } else {
                    notices.append("Invalid date '\(tok)'; expected before:YYYY-MM-DD.")
                }
                i += 1
                continue
            }

            if tok.hasPrefix("-") && tok.count > 1 {
                let val = stripQuotes(String(tok.dropFirst()))
                if !val.isEmpty {
                    excluded.append(val)
                }
                i += 1
                continue
            }

            if tok.hasPrefix("\"") && tok.hasSuffix("\"") && tok.count >= 2 {
                let inner = stripQuotes(tok)
                if !inner.isEmpty {
                    ftsParts.append("\"\(escapeQuotes(inner))\"")
                    trigramLiterals.append("\"\(escapeQuotes(inner))\"")
                }
                i += 1
                continue
            }

            if tok.hasSuffix("*") && tok.count > 1 && !tok.dropLast().contains("*") {
                let stem = escapeQuotes(String(tok.dropLast()))
                ftsParts.append("\(stem)*")
                trigramLiterals.append(stem)
                i += 1
                continue
            }

            let cleaned = stripQuotes(tok)
            if !cleaned.isEmpty {
                ftsParts.append("\"\(escapeQuotes(cleaned))\"")
                trigramLiterals.append("\"\(escapeQuotes(cleaned))\"")
            }
            i += 1
        }

        let ftsExpr = ftsParts.isEmpty ? nil : ftsParts.joined(separator: " ")
        let trigramExpr = trigramLiterals.isEmpty ? nil : trigramLiterals.joined(separator: " ")

        return ParsedSearchQuery(
            rawInput: input,
            fts5MatchExpression: ftsExpr,
            trigramSubstringQuery: trigramExpr,
            excludedTerms: excluded,
            titleFilters: titles,
            pathFilters: paths,
            includedSites: incSites,
            excludedSites: excSites,
            fileExtensions: exts,
            afterDateISO: afterDate,
            beforeDateISO: beforeDate,
            unsupportedNotices: notices
        )
    }

    private static func tokenize(_ input: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false

        for ch in input {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if (ch == "(" || ch == ")") && !inQuotes {
                if current.uppercased() == "AROUND" && ch == "(" {
                    current.append(ch)
                } else if current.uppercased().hasPrefix("AROUND(") && ch == ")" {
                    current.append(ch)
                    result.append(current)
                    current = ""
                } else {
                    if !current.isEmpty {
                        result.append(current)
                        current = ""
                    }
                    result.append(String(ch))
                }
            } else if ch.isWhitespace && !inQuotes {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    private static func parseAroundDistance(_ token: String) -> Int? {
        let upper = token.uppercased()
        guard upper.hasPrefix("AROUND("), upper.hasSuffix(")") else { return nil }
        let inner = upper.dropFirst("AROUND(".count).dropLast()
        guard let val = Int(inner), val >= 1, val <= 100 else { return nil }
        return val
    }

    private static func isValidISODate(_ value: String) -> Bool {
        value.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    private static func stripQuotes(_ value: String) -> String {
        var s = value
        if s.hasPrefix("\"") { s.removeFirst() }
        if s.hasSuffix("\"") { s.removeLast() }
        return s
    }

    private static func escapeQuotes(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "\"\"")
    }
}
