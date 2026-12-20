import Foundation

public enum FormattedMarkdownBlock: Sendable, Equatable, Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case unorderedListItem(id: Int, text: String)
    case orderedListItem(id: Int, number: String, text: String)
    case divider(id: Int)

    public var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .unorderedListItem(let id, _),
             .orderedListItem(let id, _, _),
             .divider(let id):
            return id
        }
    }

    public var rawInlineText: String? {
        switch self {
        case .heading(_, _, let text),
             .paragraph(_, let text),
             .unorderedListItem(_, let text),
             .orderedListItem(_, _, let text):
            return text
        case .divider:
            return nil
        }
    }
}

/// Parses bundled Markdown documentation into structured blocks and styled `AttributedString` runs
/// so end users never see raw `#`, `**`, `*`, `` ` ``, or `---` formatting syntax.
public enum MarkdownDocumentParser {

    public static func parseBlocks(_ markdown: String) -> [FormattedMarkdownBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var blocks: [FormattedMarkdownBlock] = []
        var paragraphBuffer: [String] = []
        var nextID = 0

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = joinParagraphLines(paragraphBuffer)
            if !joined.isEmpty {
                blocks.append(.paragraph(id: nextID, text: joined))
                nextID += 1
            }
            paragraphBuffer.removeAll(keepingCapacity: true)
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if isHorizontalRule(trimmed) {
                flushParagraph()
                blocks.append(.divider(id: nextID))
                nextID += 1
                continue
            }

            if let (level, headingText) = parseATXHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(id: nextID, level: level, text: headingText))
                nextID += 1
                continue
            }

            if let bulletText = parseUnorderedListItem(trimmed) {
                flushParagraph()
                blocks.append(.unorderedListItem(id: nextID, text: bulletText))
                nextID += 1
                continue
            }

            if let (number, itemText) = parseOrderedListItem(trimmed) {
                flushParagraph()
                blocks.append(.orderedListItem(id: nextID, number: number, text: itemText))
                nextID += 1
                continue
            }

            paragraphBuffer.append(rawLine)
        }

        flushParagraph()
        return blocks
    }

    /// Renders Markdown inline syntax (`**bold**`, `*italic*`, `***bold italic***`, `` `code` ``, `[label](url)`)
    /// into an `AttributedString` with raw formatting markers stripped.
    public static func renderInlineAttributedString(_ rawInlineMarkdown: String) -> AttributedString {
        // CommonMark can leave triple asterisks around punctuation/quotes unparsed if delimiters are non-flanking;
        // normalize `***...***` into `**_..._**` so Apple's CommonMark engine reliably styles bold+italic.
        let preprocessed = normalizeTripleEmphasis(rawInlineMarkdown)

        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )

        if let parsed = try? AttributedString(markdown: preprocessed, options: options) {
            return removingUnsafeLinks(from: parsed)
        }
        return AttributedString(stripResidualInlineSyntax(preprocessed))
    }

    /// Vault notes, imported files, and model replies are untrusted, and SwiftUI `Text` opens `.link` runs with the
    /// system handler. Only plain `https://host/...` links stay clickable; `file:`, `smb:`, `http:`, `javascript:`,
    /// `data:`, custom app schemes, and credential-bearing URLs are demoted to inert text while preserving their label.
    public static func removingUnsafeLinks(from attributed: AttributedString) -> AttributedString {
        var result = attributed
        for run in attributed.runs {
            guard let link = run.link else { continue }
            if !isSafeClickableLink(link) {
                result[run.range].link = nil
            }
        }
        return result
    }

    public static func isSafeClickableLink(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else {
            return false
        }
        return true
    }

    /// Returns the visible plain-text representation of a full Markdown document as rendered to the user.
    public static func renderVisiblePlainText(_ markdown: String) -> String {
        var out: [String] = []
        for block in parseBlocks(markdown) {
            switch block {
            case .heading(_, _, let text), .paragraph(_, let text):
                out.append(String(renderInlineAttributedString(text).characters))
            case .unorderedListItem(_, let text):
                out.append("• " + String(renderInlineAttributedString(text).characters))
            case .orderedListItem(_, let number, let text):
                out.append("\(number). " + String(renderInlineAttributedString(text).characters))
            case .divider:
                break
            }
        }
        return out.joined(separator: "\n")
    }

    // MARK: - Block Parsing Helpers

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        let unique = Set(compact)
        return unique.count == 1 && (unique.contains("-") || unique.contains("*") || unique.contains("_"))
    }

    private static func parseATXHeading(_ trimmed: String) -> (Int, String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" {
                hashes += 1
            } else {
                break
            }
        }
        guard (1...6).contains(hashes) else { return nil }
        let afterHashes = trimmed.dropFirst(hashes)
        guard afterHashes.first == " " || afterHashes.first == "\t" else { return nil }
        let cleaned = afterHashes
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
        guard !cleaned.isEmpty else { return nil }
        return (hashes, cleaned)
    }

    private static func parseUnorderedListItem(_ trimmed: String) -> String? {
        for prefix in ["- ", "* ", "+ "] {
            if trimmed.hasPrefix(prefix) {
                let text = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { return text }
            }
        }
        return nil
    }

    private static func parseOrderedListItem(_ trimmed: String) -> (String, String)? {
        var digits = ""
        var idx = trimmed.startIndex
        while idx < trimmed.endIndex, trimmed[idx].isNumber {
            digits.append(trimmed[idx])
            idx = trimmed.index(after: idx)
        }
        guard !digits.isEmpty, idx < trimmed.endIndex, trimmed[idx] == "." else { return nil }
        let afterDot = trimmed.index(after: idx)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else { return nil }
        let text = String(trimmed[trimmed.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (digits, text)
    }

    private static func joinParagraphLines(_ lines: [String]) -> String {
        var result = ""
        for (index, rawLine) in lines.enumerated() {
            let hasHardBreak = rawLine.hasSuffix("  ")
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if index == 0 {
                result = trimmed
            } else {
                let prevHadHardBreak = lines[index - 1].hasSuffix("  ")
                result += (prevHadHardBreak ? "\n" : " ") + trimmed
            }
            if hasHardBreak && index == lines.count - 1 {
                // Ignore trailing hard-break spaces at end of paragraph.
            }
        }
        return result
    }

    private static func normalizeTripleEmphasis(_ text: String) -> String {
        guard text.contains("***"),
              let regex = try? NSRegularExpression(pattern: #"\*\*\*([^\*]+?)\*\*\*"#) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "**_$1_**")
    }

    private static func stripResidualInlineSyntax(_ text: String) -> String {
        text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
    }
}
