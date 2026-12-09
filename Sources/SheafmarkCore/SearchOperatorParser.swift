import Foundation

/// Normalized searchable representation of a conversation or Markdown note evaluated strictly in volatile memory.
public struct SearchDocument: Sendable, Equatable {
    public let title: String
    public let headers: [String]
    public let body: String
    public let relativePath: String
    public let filename: String
    public let tags: [String]
    public let updatedUTC: String
    public let pinned: Bool
    public let cloudPrivate: Bool

    public init(
        title: String,
        headers: [String] = [],
        body: String = "",
        relativePath: String,
        tags: [String] = [],
        updatedUTC: String = "",
        pinned: Bool = false,
        cloudPrivate: Bool = false
    ) {
        self.title = title
        self.headers = headers
        self.body = body
        self.relativePath = relativePath
        self.filename = (relativePath as NSString).lastPathComponent
        self.tags = tags.map(MarkdownTagExtractor.normalizeTag)
        self.updatedUTC = updatedUTC
        self.pinned = pinned
        self.cloudPrivate = cloudPrivate
    }
}

public enum SearchPredicate: Sendable, Equatable {
    case term(String)
    case phrase(String)
    case prefix(String)
    case around(left: String, right: String, distance: Int)
    case hasTag
    case tag(pattern: String, isPrefix: Bool)
    case inTitle(value: String, isPrefix: Bool)
    case filename(value: String, isPrefix: Bool)
    case fileExtension(String)
    case afterDate(String)
    case beforeDate(String)
    case isPinned
    case isCloudPrivate
}

/// Recursive-descent Google/Tockslip Boolean AST with precedence: `( )` -> `-` / `NOT` -> `AND` -> `OR` / `|`.
public indirect enum SearchQueryAST: Sendable, Equatable {
    case and(SearchQueryAST, SearchQueryAST)
    case or(SearchQueryAST, SearchQueryAST)
    case not(SearchQueryAST)
    case predicate(SearchPredicate)

    public func evaluate(against document: SearchDocument) -> Bool {
        let context = SearchEvaluationContext(document: document)
        return evaluate(in: context)
    }

    internal func evaluate(in ctx: SearchEvaluationContext) -> Bool {
        switch self {
        case .and(let lhs, let rhs):
            return lhs.evaluate(in: ctx) && rhs.evaluate(in: ctx)
        case .or(let lhs, let rhs):
            return lhs.evaluate(in: ctx) || rhs.evaluate(in: ctx)
        case .not(let inner):
            return !inner.evaluate(in: ctx)
        case .predicate(let pred):
            return ctx.matches(pred)
        }
    }
}

internal struct SearchEvaluationContext {
    let document: SearchDocument
    let loweredCombinedText: String
    let normalizedPhraseText: String
    let loweredWords: [String]
    let loweredHeadersAndTitle: [String]
    let loweredRelativePath: String
    let loweredFilename: String
    let datePrefixISO: String

    init(document: SearchDocument) {
        self.document = document
        let tagBlob = document.tags.map { "#\($0) \($0)" }.joined(separator: " ")
        let headerBlob = document.headers.joined(separator: " ")
        let combined = "\(document.title)\n\(headerBlob)\n\(document.body)\n\(document.relativePath)\n\(tagBlob)"
        let lowered = combined.precomposedStringWithCompatibilityMapping.lowercased()
        self.loweredCombinedText = lowered
        self.normalizedPhraseText = lowered
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        self.loweredWords = lowered
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        var hList = [document.title.precomposedStringWithCompatibilityMapping.lowercased()]
        for h in document.headers {
            hList.append(h.precomposedStringWithCompatibilityMapping.lowercased())
        }
        self.loweredHeadersAndTitle = hList
        self.loweredRelativePath = document.relativePath.precomposedStringWithCompatibilityMapping.lowercased()
        self.loweredFilename = document.filename.precomposedStringWithCompatibilityMapping.lowercased()
        self.datePrefixISO = String(document.updatedUTC.prefix(10))
    }

    func matches(_ predicate: SearchPredicate) -> Bool {
        switch predicate {
        case .term(let raw):
            let needle = raw.precomposedStringWithCompatibilityMapping.lowercased()
            guard !needle.isEmpty else { return true }
            return loweredCombinedText.contains(needle)

        case .phrase(let raw):
            let needle = raw.precomposedStringWithCompatibilityMapping
                .lowercased()
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            guard !needle.isEmpty else { return true }
            return normalizedPhraseText.contains(needle)

        case .prefix(let rawStem):
            let stem = rawStem.precomposedStringWithCompatibilityMapping.lowercased()
            guard !stem.isEmpty else { return true }
            if loweredWords.contains(where: { $0.hasPrefix(stem) }) {
                return true
            }
            return loweredCombinedText.contains(stem)

        case .around(let leftRaw, let rightRaw, let distance):
            let left = leftRaw.precomposedStringWithCompatibilityMapping.lowercased()
            let right = rightRaw.precomposedStringWithCompatibilityMapping.lowercased()
            guard !left.isEmpty, !right.isEmpty else { return true }
            var leftPositions: [Int] = []
            var rightPositions: [Int] = []
            for (idx, word) in loweredWords.enumerated() {
                if word == left || word.hasPrefix(left) { leftPositions.append(idx) }
                if word == right || word.hasPrefix(right) { rightPositions.append(idx) }
            }
            // SQLite FTS5 NEAR(a b, N) allows at most N intervening tokens => index delta <= N + 1.
            let maxDelta = max(1, distance + 1)
            for lPos in leftPositions {
                for rPos in rightPositions where abs(lPos - rPos) <= maxDelta {
                    return true
                }
            }
            return false

        case .hasTag:
            return !document.tags.isEmpty

        case .tag(let pattern, let isPrefix):
            let normalized = MarkdownTagExtractor.normalizeTag(pattern)
            guard !normalized.isEmpty else { return !document.tags.isEmpty }
            if isPrefix {
                return document.tags.contains { $0.hasPrefix(normalized) }
            }
            return document.tags.contains(normalized)

        case .inTitle(let value, let isPrefix):
            let needle = value.precomposedStringWithCompatibilityMapping.lowercased()
            guard !needle.isEmpty else { return true }
            if isPrefix {
                return loweredHeadersAndTitle.contains { header in
                    header.components(separatedBy: CharacterSet.alphanumerics.inverted)
                        .contains { $0.hasPrefix(needle) } || header.contains(needle)
                }
            }
            return loweredHeadersAndTitle.contains { $0.contains(needle) }

        case .filename(let value, let isPrefix):
            let needle = value.precomposedStringWithCompatibilityMapping.lowercased()
            guard !needle.isEmpty else { return true }
            if isPrefix {
                return loweredFilename.hasPrefix(needle)
                    || loweredRelativePath.contains(needle)
            }
            return loweredFilename.contains(needle) || loweredRelativePath.contains(needle)

        case .fileExtension(let rawExt):
            let clean = rawExt.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !clean.isEmpty else { return true }
            return loweredRelativePath.hasSuffix(".\(clean)")

        case .afterDate(let isoDate):
            guard datePrefixISO.count == 10 else { return false }
            return datePrefixISO >= isoDate

        case .beforeDate(let isoDate):
            guard datePrefixISO.count == 10 else { return false }
            return datePrefixISO <= isoDate

        case .isPinned:
            return document.pinned

        case .isCloudPrivate:
            return document.cloudPrivate
        }
    }
}

public struct ParsedSearchQuery: Sendable, Equatable {
    public let rawInput: String
    public let ast: SearchQueryAST?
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

    public func matches(_ document: SearchDocument) -> Bool {
        guard let ast else { return true }
        return ast.evaluate(against: document)
    }
}

/// Parses Tockslip + Google-styled Core Boolean, Tag/Untagged, and Scoped search operators
/// strictly inside the Vault Search field and explicit `search:` directive lines.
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
        let rawTokens = tokenize(input)
        var collector = MetadataCollector()
        let lexed = buildLexTokens(from: rawTokens, collector: &collector)

        var parser = ASTRecursiveDescentParser(tokens: lexed)
        let ast = parser.parseRoot()

        let ftsExpr = collector.ftsParts.isEmpty ? nil : collector.ftsParts.joined(separator: " ")
        let trigramExpr = collector.trigramLiterals.isEmpty ? nil : collector.trigramLiterals.joined(separator: " ")

        return ParsedSearchQuery(
            rawInput: input,
            ast: ast,
            fts5MatchExpression: ftsExpr,
            trigramSubstringQuery: trigramExpr,
            excludedTerms: collector.excludedTerms,
            titleFilters: collector.titleFilters,
            pathFilters: collector.pathFilters,
            includedSites: collector.includedSites,
            excludedSites: collector.excludedSites,
            fileExtensions: collector.fileExtensions,
            afterDateISO: collector.afterDateISO,
            beforeDateISO: collector.beforeDateISO,
            unsupportedNotices: collector.unsupportedNotices
        )
    }

    // MARK: - Lexer & Recursive-Descent AST Builder

    private enum LexToken: Equatable {
        case leftParen
        case rightParen
        case andOp
        case orOp
        case notOp
        case atom(SearchQueryAST)
    }

    private struct MetadataCollector {
        var ftsParts: [String] = []
        var trigramLiterals: [String] = []
        var excludedTerms: [String] = []
        var titleFilters: [String] = []
        var pathFilters: [String] = []
        var includedSites: [String] = []
        var excludedSites: [String] = []
        var fileExtensions: [String] = []
        var afterDateISO: String?
        var beforeDateISO: String?
        var unsupportedNotices: [String] = []
    }

    private static func buildLexTokens(from rawTokens: [String], collector: inout MetadataCollector) -> [LexToken] {
        var out: [LexToken] = []
        var i = 0

        while i < rawTokens.count {
            let tok = rawTokens[i]
            let lower = tok.lowercased()

            // Proximity: `termA AROUND(N) termB`
            if i + 2 < rawTokens.count,
               tok != "(" && tok != ")" && tok != "AND" && tok != "OR" && tok != "NOT" && tok != "|" && tok != "-",
               let distance = parseAroundDistance(rawTokens[i + 1]) {
                let left = stripQuotes(tok)
                let right = stripQuotes(rawTokens[i + 2])
                if !left.isEmpty && !right.isEmpty {
                    collector.ftsParts.append("NEAR(\"\(escapeQuotes(left))\" \"\(escapeQuotes(right))\", \(distance))")
                    collector.trigramLiterals.append(left)
                    out.append(.atom(.predicate(.around(left: left, right: right, distance: distance))))
                    i += 3
                    continue
                }
            }

            if tok == "(" {
                collector.ftsParts.append("(")
                out.append(.leftParen)
                i += 1
                continue
            }
            if tok == ")" {
                collector.ftsParts.append(")")
                out.append(.rightParen)
                i += 1
                continue
            }
            if tok == "AND" {
                collector.ftsParts.append("AND")
                out.append(.andOp)
                i += 1
                continue
            }
            if tok == "OR" || tok == "|" {
                collector.ftsParts.append("OR")
                out.append(.orOp)
                i += 1
                continue
            }
            if tok == "NOT" {
                out.append(.notOp)
                i += 1
                continue
            }
            // Negated parenthesized group `-(...)` -> tokenized as `-` followed by `(`.
            if tok == "-" {
                if i + 1 < rawTokens.count, rawTokens[i + 1] == "(" {
                    out.append(.notOp)
                }
                i += 1
                continue
            }

            // Unsupported operators reported cleanly.
            if lower.hasPrefix("define:") || lower.hasPrefix("allintitle:") || lower.hasPrefix("allintext:") || lower.hasPrefix("allinurl:") {
                let prefix = tok.split(separator: ":").first.map(String.init) ?? tok
                collector.unsupportedNotices.append("Operator '\(prefix):' is not supported in Vault Search.")
                i += 1
                continue
            }
            if tok.contains("..") && tok.range(of: #"^\d+\.\.\d+$"#, options: .regularExpression) != nil {
                collector.unsupportedNotices.append("Numeric range '\(tok)' is not supported; use after:YYYY-MM-DD or before:YYYY-MM-DD.")
                i += 1
                continue
            }
            if tok.hasPrefix("*") && tok.count > 1 {
                collector.unsupportedNotices.append("Leading wildcard '\(tok)' is not supported; trailing prefix 'term*' is supported.")
                i += 1
                continue
            }

            // Web-grounding site filters (kept for provider search directives).
            if lower.hasPrefix("-site:") {
                let val = String(tok.dropFirst("-site:".count))
                if !val.isEmpty { collector.excludedSites.append(val) }
                i += 1
                continue
            }
            if lower.hasPrefix("site:") {
                let val = String(tok.dropFirst("site:".count))
                if !val.isEmpty { collector.includedSites.append(val) }
                i += 1
                continue
            }

            // Negated operator / tag / phrase / term prefix (`-...`).
            let isNegated = tok.hasPrefix("-") && tok.count > 1
            let effectiveTok = isNegated ? String(tok.dropFirst()) : tok
            let effectiveLower = effectiveTok.lowercased()

            if let parsedAtom = parseScopedOrAtomicToken(
                token: effectiveTok,
                lower: effectiveLower,
                isNegated: isNegated,
                collector: &collector
            ) {
                out.append(.atom(isNegated ? .not(parsedAtom) : parsedAtom))
            }

            i += 1
        }

        // Prune dangling binary operators or empty parentheses from `ftsParts` if scoped-only filters were consumed.
        collector.ftsParts = sanitizeFTSParts(collector.ftsParts)
        return out
    }

    private static func parseScopedOrAtomicToken(
        token: String,
        lower: String,
        isNegated: Bool,
        collector: inout MetadataCollector
    ) -> SearchQueryAST? {
        // `has:tag` / `has:tags`
        if lower == "has:tag" || lower == "has:tags" {
            return .predicate(.hasTag)
        }
        // `is:tagged` / `is:untagged` / `is:pinned` / `is:private` / `is:cloud-private`
        if lower == "is:tagged" {
            return .predicate(.hasTag)
        }
        if lower == "is:untagged" {
            return .not(.predicate(.hasTag))
        }
        if lower == "is:pinned" {
            return .predicate(.isPinned)
        }
        if lower == "is:private" || lower == "is:cloud-private" || lower == "is:cloud_private" {
            return .predicate(.isCloudPrivate)
        }

        // `tag:<name>` (supports `tag:prefix*` wildcard)
        if lower.hasPrefix("tag:") {
            let rawVal = stripQuotes(String(token.dropFirst("tag:".count)))
            guard !rawVal.isEmpty else { return nil }
            let (pattern, isPrefix) = splitTrailingWildcard(rawVal)
            guard !pattern.isEmpty else { return nil }
            return .predicate(.tag(pattern: pattern, isPrefix: isPrefix))
        }

        // `#<name>` direct plain-tag shorthand (supports `#prefix*` wildcard)
        if token.hasPrefix("#") && token.count > 1 {
            let rawVal = String(token.dropFirst())
            let (pattern, isPrefix) = splitTrailingWildcard(rawVal)
            guard !pattern.isEmpty else { return nil }
            return .predicate(.tag(pattern: pattern, isPrefix: isPrefix))
        }

        // `intitle:<term>` / `inheader:<term>`
        if lower.hasPrefix("intitle:") || lower.hasPrefix("inheader:") {
            let prefixLen = lower.hasPrefix("intitle:") ? "intitle:".count : "inheader:".count
            let rawVal = stripQuotes(String(token.dropFirst(prefixLen)))
            guard !rawVal.isEmpty else { return nil }
            let (val, isPrefix) = splitTrailingWildcard(rawVal)
            guard !val.isEmpty else { return nil }
            if !isNegated { collector.titleFilters.append(val) }
            return .predicate(.inTitle(value: val, isPrefix: isPrefix))
        }

        // `filename:<term>` / `inpath:<term>`
        if lower.hasPrefix("filename:") || lower.hasPrefix("inpath:") {
            let prefixLen = lower.hasPrefix("filename:") ? "filename:".count : "inpath:".count
            let rawVal = stripQuotes(String(token.dropFirst(prefixLen)))
            guard !rawVal.isEmpty else { return nil }
            let (val, isPrefix) = splitTrailingWildcard(rawVal)
            guard !val.isEmpty else { return nil }
            if !isNegated { collector.pathFilters.append(val) }
            return .predicate(.filename(value: val, isPrefix: isPrefix))
        }

        // `filetype:<ext>` / `ext:<ext>`
        if lower.hasPrefix("filetype:") || lower.hasPrefix("ext:") {
            let prefixLen = lower.hasPrefix("filetype:") ? "filetype:".count : "ext:".count
            let val = stripQuotes(String(token.dropFirst(prefixLen)))
            guard !val.isEmpty else { return nil }
            if !isNegated { collector.fileExtensions.append(val) }
            return .predicate(.fileExtension(val))
        }

        // `after:YYYY-MM-DD`
        if lower.hasPrefix("after:") {
            let val = String(token.dropFirst("after:".count))
            if isValidISODate(val) {
                if !isNegated { collector.afterDateISO = val }
                return .predicate(.afterDate(val))
            } else {
                collector.unsupportedNotices.append("Invalid date '\(isNegated ? "-" : "")\(token)'; expected after:YYYY-MM-DD.")
                return nil
            }
        }

        // `before:YYYY-MM-DD`
        if lower.hasPrefix("before:") {
            let val = String(token.dropFirst("before:".count))
            if isValidISODate(val) {
                if !isNegated { collector.beforeDateISO = val }
                return .predicate(.beforeDate(val))
            } else {
                collector.unsupportedNotices.append("Invalid date '\(isNegated ? "-" : "")\(token)'; expected before:YYYY-MM-DD.")
                return nil
            }
        }

        // Quoted exact phrase `"exact phrase"` (or `-"exact phrase"`)
        if token.hasPrefix("\"") && token.hasSuffix("\"") && token.count >= 2 {
            let inner = stripQuotes(token)
            guard !inner.isEmpty else { return nil }
            if isNegated {
                collector.excludedTerms.append(inner)
            } else {
                collector.ftsParts.append("\"\(escapeQuotes(inner))\"")
                collector.trigramLiterals.append("\"\(escapeQuotes(inner))\"")
            }
            return .predicate(.phrase(inner))
        }

        // Trailing prefix wildcard `prefix*`
        if token.hasSuffix("*") && token.count > 1 && !token.dropLast().contains("*") {
            let stem = stripQuotes(String(token.dropLast()))
            guard !stem.isEmpty else { return nil }
            if isNegated {
                collector.excludedTerms.append(stem)
            } else {
                collector.ftsParts.append("\(escapeQuotes(stem))*")
                collector.trigramLiterals.append(stem)
            }
            return .predicate(.prefix(stem))
        }

        // Plain term
        let cleaned = stripQuotes(token)
        guard !cleaned.isEmpty else { return nil }
        if isNegated {
            collector.excludedTerms.append(cleaned)
        } else {
            collector.ftsParts.append("\"\(escapeQuotes(cleaned))\"")
            collector.trigramLiterals.append("\"\(escapeQuotes(cleaned))\"")
        }
        return .predicate(.term(cleaned))
    }

    private struct ASTRecursiveDescentParser {
        let tokens: [LexToken]
        var pos: Int = 0

        mutating func parseRoot() -> SearchQueryAST? {
            var root: SearchQueryAST?
            while pos < tokens.count {
                if tokens[pos] == .rightParen {
                    // Skip stray closing paren gracefully.
                    pos += 1
                    continue
                }
                guard let expr = parseOr() else {
                    pos += 1
                    continue
                }
                if let existing = root {
                    root = .and(existing, expr)
                } else {
                    root = expr
                }
            }
            return root
        }

        // Precedence 4 (lowest): OR / |
        private mutating func parseOr() -> SearchQueryAST? {
            guard var lhs = parseAnd() else { return nil }
            while pos < tokens.count, tokens[pos] == .orOp {
                pos += 1
                if let rhs = parseAnd() {
                    lhs = .or(lhs, rhs)
                }
            }
            return lhs
        }

        // Precedence 3: explicit AND or implicit whitespace AND
        private mutating func parseAnd() -> SearchQueryAST? {
            guard var lhs = parseUnary() else { return nil }
            while pos < tokens.count {
                if tokens[pos] == .andOp {
                    pos += 1
                    if let rhs = parseUnary() {
                        lhs = .and(lhs, rhs)
                    }
                    continue
                }
                if tokens[pos] == .orOp || tokens[pos] == .rightParen {
                    break
                }
                if let rhs = parseUnary() {
                    lhs = .and(lhs, rhs)
                } else {
                    break
                }
            }
            return lhs
        }

        // Precedence 2: Unary NOT / -(...)
        private mutating func parseUnary() -> SearchQueryAST? {
            guard pos < tokens.count else { return nil }
            if tokens[pos] == .notOp {
                pos += 1
                guard let inner = parseUnary() else { return nil }
                return .not(inner)
            }
            return parsePrimary()
        }

        // Precedence 1 (highest): ( ... ) or atomic predicate
        private mutating func parsePrimary() -> SearchQueryAST? {
            guard pos < tokens.count else { return nil }
            switch tokens[pos] {
            case .leftParen:
                pos += 1
                let inner = parseOr()
                if pos < tokens.count && tokens[pos] == .rightParen {
                    pos += 1
                }
                return inner
            case .atom(let node):
                pos += 1
                return node
            default:
                return nil
            }
        }
    }

    // MARK: - Tokenizer & Utilities

    private static func tokenize(_ input: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false

        for ch in input {
            if ch == "\"" {
                inQuotes.toggle()
                current.append(ch)
            } else if ch == "|" && !inQuotes {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
                result.append("|")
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

    private static func splitTrailingWildcard(_ value: String) -> (String, Bool) {
        if value.hasSuffix("*") && value.count > 1 && !value.dropLast().contains("*") {
            return (String(value.dropLast()), true)
        }
        return (value, false)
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

    private static func sanitizeFTSParts(_ parts: [String]) -> [String] {
        var cleaned: [String] = []
        for part in parts {
            if (part == "AND" || part == "OR") {
                if let last = cleaned.last, last != "(" && last != "AND" && last != "OR" {
                    cleaned.append(part)
                }
            } else if part == ")" {
                if cleaned.last == "(" {
                    cleaned.removeLast()
                } else if cleaned.last == "AND" || cleaned.last == "OR" {
                    cleaned.removeLast()
                    if cleaned.last == "(" {
                        cleaned.removeLast()
                    } else {
                        cleaned.append(")")
                    }
                } else if cleaned.contains("(") {
                    cleaned.append(")")
                }
            } else {
                cleaned.append(part)
            }
        }
        while let last = cleaned.last, last == "AND" || last == "OR" || last == "(" {
            cleaned.removeLast()
        }
        let openCount = cleaned.filter { $0 == "(" }.count
        let closeCount = cleaned.filter { $0 == ")" }.count
        if openCount != closeCount {
            return cleaned.filter { $0 != "(" && $0 != ")" }
        }
        return cleaned
    }
}
