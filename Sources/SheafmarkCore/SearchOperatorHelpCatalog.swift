import Foundation

public struct SearchOperatorHelpEntry: Sendable, Equatable, Identifiable {
    public let id: String
    public let category: String
    public let menuTitle: String
    public let syntax: String
    public let behavior: String
    public let example: String
    public let insertTemplate: String

    public init(
        id: String,
        category: String,
        menuTitle: String,
        syntax: String,
        behavior: String,
        example: String,
        insertTemplate: String
    ) {
        self.id = id
        self.category = category
        self.menuTitle = menuTitle
        self.syntax = syntax
        self.behavior = behavior
        self.example = example
        self.insertTemplate = insertTemplate
    }
}

/// 100% static, offline, Zero-PII catalog of valid Vault Search Boolean & tag/untagged operators
/// for macOS `Help > Search Operators & Commands Reference` and `Help > Insert Search Operator`.
/// Never records or persists private user search queries to disk.
public enum SearchOperatorHelpCatalog {

    public static let operators: [SearchOperatorHelpEntry] = [
        SearchOperatorHelpEntry(
            id: "has-tag",
            category: "Tags & Triage",
            menuTitle: "has:tag — Conversations & Notes With Tags",
            syntax: "has:tag (alias: is:tagged)",
            behavior: "Filters to conversations and notes containing at least one valid plain-text #tag or YAML tag.",
            example: "has:tag after:2026-12-01",
            insertTemplate: "has:tag"
        ),
        SearchOperatorHelpEntry(
            id: "untagged",
            category: "Tags & Triage",
            menuTitle: "is:untagged / -has:tag — Conversations & Notes Without Tags",
            syntax: "-has:tag (alias: is:untagged)",
            behavior: "Filters to untagged conversations and notes (zero tags — ideal for inbox triage).",
            example: "is:untagged",
            insertTemplate: "is:untagged"
        ),
        SearchOperatorHelpEntry(
            id: "specific-tag",
            category: "Tags & Triage",
            menuTitle: "tag:<name> — Match Specific Tag (Supports tag:prefix*)",
            syntax: "tag:<name> or #<name>",
            behavior: "Matches conversations and notes carrying that tag (case-insensitive; supports prefix wildcards for nested tags like #library/koha).",
            example: "tag:library*",
            insertTemplate: "tag:"
        ),
        SearchOperatorHelpEntry(
            id: "exclude-tag",
            category: "Tags & Triage",
            menuTitle: "-tag:<name> — Exclude Specific Tag",
            syntax: "-tag:<name> or -#<name>",
            behavior: "Excludes conversations and notes carrying that tag (supports wildcards like -tag:draft*).",
            example: "has:tag -tag:archive",
            insertTemplate: "-tag:"
        ),
        SearchOperatorHelpEntry(
            id: "bool-and",
            category: "Core Boolean",
            menuTitle: "AND — Require All Terms",
            syntax: "term1 term2 or term1 AND term2",
            behavior: "Matches conversations and notes containing every listed term (case-insensitive).",
            example: "koha AND z3950",
            insertTemplate: "AND "
        ),
        SearchOperatorHelpEntry(
            id: "bool-or",
            category: "Core Boolean",
            menuTitle: "OR / | — Match Either Term",
            syntax: "term1 OR term2 (also |)",
            behavior: "Matches conversations and notes containing either term (use uppercase OR or |).",
            example: "koha OR alma",
            insertTemplate: "OR "
        ),
        SearchOperatorHelpEntry(
            id: "bool-not",
            category: "Core Boolean",
            menuTitle: "-term / NOT — Exclude Term, Phrase, or Group",
            syntax: "-term, -\"phrase\", -( ... ), or NOT term",
            behavior: "Excludes matches for a term, exact phrase, operator, or parenthesized group (never place a space after -).",
            example: "(koha OR folio) -(draft OR archive)",
            insertTemplate: "-"
        ),
        SearchOperatorHelpEntry(
            id: "exact-phrase",
            category: "Core Boolean",
            menuTitle: "\"exact phrase\" — Exact Contiguous Phrase",
            syntax: "\"exact phrase\"",
            behavior: "Matches the exact contiguous word or character sequence (case-insensitive).",
            example: "\"coastal settlement\"",
            insertTemplate: "\"\""
        ),
        SearchOperatorHelpEntry(
            id: "group-parens",
            category: "Core Boolean",
            menuTitle: "( ... ) — Group Boolean Expressions",
            syntax: "(expr1 OR expr2) expr3",
            behavior: "Controls evaluation order: ( ) -> - / NOT -> AND -> OR.",
            example: "(essay OR research) -draft",
            insertTemplate: "()"
        ),
        SearchOperatorHelpEntry(
            id: "prefix-wildcard",
            category: "Wildcard & Proximity",
            menuTitle: "prefix* — Prefix Stem Truncation",
            syntax: "prefix*",
            behavior: "Matches words starting with the prefix (leading *suffix is unsupported).",
            example: "librar*",
            insertTemplate: "*"
        ),
        SearchOperatorHelpEntry(
            id: "around-proximity",
            category: "Wildcard & Proximity",
            menuTitle: "AROUND(N) — Word Proximity Search",
            syntax: "term1 AROUND(N) term2",
            behavior: "Matches when term1 and term2 appear within N words of each other.",
            example: "archival AROUND(5) narratives",
            insertTemplate: "AROUND(5) "
        ),
        SearchOperatorHelpEntry(
            id: "intitle",
            category: "Scoped Fields",
            menuTitle: "intitle:<term> — Search Title & Markdown Headers",
            syntax: "intitle:<term> (alias: inheader:<term>)",
            behavior: "Restricts match to the note title, Line 1, and ATX Markdown headers (# through ######).",
            example: "intitle:\"quantum optics\"",
            insertTemplate: "intitle:"
        ),
        SearchOperatorHelpEntry(
            id: "filename",
            category: "Scoped Fields",
            menuTitle: "filename:<term> / inpath:<term> — Match Filename or Folder Path",
            syntax: "filename:<term> or inpath:<term>",
            behavior: "Matches against the .md filename or relative subfolder path inside your Vault.",
            example: "inpath:Projects filename:essay",
            insertTemplate: "filename:"
        ),
        SearchOperatorHelpEntry(
            id: "date-after",
            category: "Date & Workspace Filters",
            menuTitle: "after:YYYY-MM-DD — Updated On or After Date",
            syntax: "after:YYYY-MM-DD",
            behavior: "Filters to conversations and notes updated on or after the specified ISO date.",
            example: "has:tag after:2026-12-01",
            insertTemplate: "after:2026-12-01"
        ),
        SearchOperatorHelpEntry(
            id: "date-before",
            category: "Date & Workspace Filters",
            menuTitle: "before:YYYY-MM-DD — Updated On or Before Date",
            syntax: "before:YYYY-MM-DD",
            behavior: "Filters to conversations and notes updated on or before the specified ISO date.",
            example: "is:untagged before:2026-12-31",
            insertTemplate: "before:2026-12-31"
        ),
        SearchOperatorHelpEntry(
            id: "is-pinned",
            category: "Date & Workspace Filters",
            menuTitle: "is:pinned / -is:pinned — Pinned Custom Instruction Notes",
            syntax: "is:pinned or -is:pinned",
            behavior: "Filters to notes pinned in active memory (or excludes pinned notes).",
            example: "is:pinned",
            insertTemplate: "is:pinned"
        ),
        SearchOperatorHelpEntry(
            id: "is-private",
            category: "Date & Workspace Filters",
            menuTitle: "is:private — Cloud-Private Local-Only Notes",
            syntax: "is:private (alias: is:cloud-private)",
            behavior: "Filters to notes marked Cloud-Private (strictly local on this Mac).",
            example: "is:private has:tag",
            insertTemplate: "is:private"
        )
    ]

    /// Generates clean Markdown rendered via `FormattedMarkdownDocumentView` inside `Help > Search Operators & Commands Reference`.
    public static func formattedReferenceMarkdown() -> String {
        var lines: [String] = [
            "# Search Operators & Commands Reference",
            "",
            "Filter conversations, notes, keywords, Boolean logic, **tagged conversations**, and **untagged conversations** inside the **Vault Search** box or on any prompt line starting with `search:`. Queries are evaluated strictly in volatile memory and never logged to disk.",
            "",
            "## Syntax & Precedence Rules",
            "- **No space after colon or minus:** Write `tag:koha`, `-has:tag`, and `-draft` (not `tag: koha` or `- draft`).",
            "- **Operator precedence:** `( )` first, then `-` / `NOT`, then `AND` (or space), then `OR` / `|`.",
            "- **CommonMark plain tags:** Write tags as single tokens without spaces, such as `#koha`, `#book-notes`, `#book_notes`, `#library/koha`, or `#圖書館`. ATX headers (`# Heading`), URL fragments (`https://example.org/page#top`), `C#`, and pure numbers (`#42`) are never misread as tags. Existing YAML `tags:` frontmatter lines are also indexed read-only.",
            "",
            "## Custom Shortcut Keys",
            "- **Vanilla Default (None Assigned):** Sheafmark assigns no shortcut keys by default on first startup.",
            "- **View & Customize:** Open **Help > Shortcut Keys** for the alphabetical list of all app elements, or open **Settings > Shortcut Keys** to assign or change shortcuts for **Focus Vault Search**, **Clear Vault Search**, **New Conversation**, **Attach Files or Add Folders**, and every other control.",
            ""
        ]

        let categoryOrder = [
            "Tags & Triage",
            "Core Boolean",
            "Wildcard & Proximity",
            "Scoped Fields",
            "Date & Workspace Filters"
        ]

        for category in categoryOrder {
            let group = operators.filter { $0.category == category }
            guard !group.isEmpty else { continue }
            lines.append("## \(category)")
            for op in group {
                lines.append("- **\(op.syntax):** \(op.behavior) Example: `\(op.example)`")
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }
}
