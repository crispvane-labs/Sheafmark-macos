import Foundation

public struct CatalogClassificationResult: Sendable, Equatable {
    public let scheme: ClassificationScheme
    public let code: String
    public let groupHeading: String
}

public struct MemoryCatalogRow: Sendable, Equatable {
    public let noteID: UUID
    public let updatedUTC: String
    public let classification: CatalogClassificationResult
    public let tableOfContentsPath: String
    public let title: String
    public let tags: [String]
    public let singleSentenceExcerpt: String
    public let relativePath: String
    public let referenceCount: Int
    public let bodySHA256: String
    public let revision: String
    public let resolvedContextTier: MemoryContextFallbackTier
    public let sentenceMemories: [SentenceMemoryUnit]
    public let analysisOrigin: MemoryAnalysisOrigin

    public init(
        noteID: UUID,
        updatedUTC: String,
        classification: CatalogClassificationResult,
        tableOfContentsPath: String,
        title: String,
        tags: [String],
        singleSentenceExcerpt: String,
        relativePath: String,
        referenceCount: Int,
        bodySHA256: String,
        revision: String,
        resolvedContextTier: MemoryContextFallbackTier = .encapsulatedParagraph,
        sentenceMemories: [SentenceMemoryUnit] = [],
        analysisOrigin: MemoryAnalysisOrigin = .localOnDeviceSentenceFirst
    ) {
        self.noteID = noteID
        self.updatedUTC = updatedUTC
        self.classification = classification
        self.tableOfContentsPath = tableOfContentsPath
        self.title = title
        self.tags = tags
        self.singleSentenceExcerpt = singleSentenceExcerpt
        self.relativePath = relativePath
        self.referenceCount = referenceCount
        self.bodySHA256 = bodySHA256
        self.revision = revision
        self.resolvedContextTier = resolvedContextTier
        self.sentenceMemories = sentenceMemories
        self.analysisOrigin = analysisOrigin
    }
}

/// Validates subject codes against bundled commercial-safe tables (`LCC`, `DECIMAL_1876_PD`, `ANZSRC_2020_CCBY4`)
/// and exports disposable Markdown (`ai_memories_index.md`) or optional RFC 4180 CSV (`ai_memories_catalog.csv`
/// & sentence-level `ai_memories_sentences.csv`) overviews.
public enum MemoryCatalogExporter {
    public static let derivedMarkdownIndexRelativePath = "AI memories/ai_memories_index.md"
    public static let derivedCatalogCSVRelativePath = "AI memories/ai_memories_catalog.csv"
    public static let derivedSentenceCSVRelativePath = "AI memories/ai_memories_sentences.csv"

    public static let sentenceCSVHeader = [
        "sentence_id",
        "note_id",
        "updated_utc",
        "classification_system",
        "classification_code",
        "classification_group",
        "resolved_context_tier",
        "paragraph_index",
        "sentence_index",
        "sentence_text",
        "encapsulated_paragraph_excerpt",
        "analysis_origin",
        "relative_path",
        "tags_labels"
    ].joined(separator: ",")

    public static let csvHeader = [
        "note_id",
        "updated_utc",
        "classification_system",
        "classification_code",
        "classification_group",
        "table_of_contents_path",
        "title",
        "tags_labels",
        "single_sentence_excerpt",
        "relative_path",
        "reference_count",
        "body_sha256",
        "revision"
    ].joined(separator: ",")

    private static let lccTopLevelOutline: [String: String] = [
        "A": "General Works",
        "B": "Philosophy, Psychology, Religion",
        "C": "Auxiliary Sciences of History",
        "D": "World History",
        "E": "History of the Americas",
        "G": "Geography, Anthropology, Recreation",
        "GV": "Recreation and Leisure",
        "H": "Social Sciences",
        "HB": "Economic Theory and Demography",
        "HG": "Finance",
        "J": "Political Science",
        "K": "Law",
        "L": "Education",
        "M": "Music",
        "N": "Fine Arts",
        "P": "Language and Literature",
        "PN": "Literature (General)",
        "PR": "English Literature",
        "Q": "Science",
        "QA": "Mathematics and Computer Science",
        "R": "Medicine",
        "S": "Agriculture",
        "T": "Technology",
        "TX": "Home Economics and Hospitality",
        "Z": "Bibliography and Library Science"
    ]

    // Public-domain 1876 three-digit divisions (zero OCLC marks).
    private static let decimal1876Divisions: [String: String] = [
        "000": "General Works and Bibliography",
        "100": "Philosophy",
        "200": "Theology",
        "300": "Sociology",
        "330": "Political Economy",
        "400": "Philology",
        "500": "Natural Science",
        "510": "Mathematics",
        "600": "Useful Arts",
        "610": "Medicine",
        "640": "Domestic Economy",
        "700": "Fine Arts",
        "790": "Amusements",
        "800": "Literature",
        "820": "English Literature",
        "900": "History",
        "910": "Geography and Description"
    ]

    // Australian & New Zealand Standard Research Classification (ANZSRC 2020) — Fields of Research (FoR), CC BY 4.0 (ABS & Stats NZ).
    private static let anzsrc2020Divisions: [String: String] = [
        "30": "Agricultural, Veterinary and Food Sciences",
        "31": "Biological Sciences",
        "32": "Biomedical and Clinical Sciences",
        "33": "Built Environment and Design",
        "34": "Chemical Sciences",
        "35": "Commerce, Management, Tourism and Services",
        "36": "Creative Arts and Writing",
        "37": "Earth Sciences",
        "38": "Economics",
        "39": "Education",
        "40": "Engineering",
        "41": "Environmental Sciences",
        "42": "Health Sciences",
        "43": "History, Heritage and Archaeology",
        "44": "Human Society",
        "45": "Indigenous Studies",
        "46": "Information and Computing Sciences",
        "47": "Language, Communication and Culture",
        "48": "Law and Legal Studies",
        "49": "Mathematical Sciences",
        "50": "Philosophy and Religious Studies",
        "51": "Physical Sciences",
        "52": "Psychology"
    ]

    /// Validates a candidate code against the bundled scheme table; unknown/invented codes become `UNCLASSIFIED`.
    public static func validateClassification(
        scheme: ClassificationScheme,
        candidateCode: String?
    ) -> CatalogClassificationResult {
        guard scheme != .none,
              let raw = candidateCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              !raw.isEmpty else {
            return CatalogClassificationResult(scheme: scheme, code: "UNCLASSIFIED", groupHeading: "")
        }

        let table: [String: String]
        switch scheme {
        case .lcc:
            table = lccTopLevelOutline
        case .decimal1876PD:
            table = decimal1876Divisions
        case .anzsrc2020CCBY4:
            table = anzsrc2020Divisions
        case .none:
            return CatalogClassificationResult(scheme: .none, code: "UNCLASSIFIED", groupHeading: "")
        }

        if let heading = table[raw] {
            return CatalogClassificationResult(scheme: scheme, code: raw, groupHeading: heading)
        }
        return CatalogClassificationResult(scheme: scheme, code: "UNCLASSIFIED", groupHeading: "")
    }

    public static func candidateCodes(for scheme: ClassificationScheme) -> [(code: String, heading: String)] {
        let table: [String: String]
        switch scheme {
        case .lcc: table = lccTopLevelOutline
        case .decimal1876PD: table = decimal1876Divisions
        case .anzsrc2020CCBY4: table = anzsrc2020Divisions
        case .none: return []
        }
        return table.keys.sorted().compactMap { key in
            table[key].map { (key, $0) }
        }
    }

    /// Renders strict RFC 4180 UTF-8 CSV sorted newest-first (`updated_utc` descending) with leading `'` formula escaping.
    public static func renderCSV(rows: [MemoryCatalogRow]) -> String {
        let sorted = rows.sorted { $0.updatedUTC > $1.updatedUTC }
        var lines: [String] = [csvHeader]

        for row in sorted {
            let fields: [String] = [
                row.noteID.uuidString,
                FilenameSanitizer.escapeCSVFormulaCell(row.updatedUTC),
                row.classification.scheme.rawValue,
                row.classification.code,
                FilenameSanitizer.escapeCSVFormulaCell(row.classification.groupHeading),
                FilenameSanitizer.escapeCSVFormulaCell(row.tableOfContentsPath),
                FilenameSanitizer.escapeCSVFormulaCell(row.title),
                FilenameSanitizer.escapeCSVFormulaCell(row.tags.joined(separator: ";")),
                FilenameSanitizer.escapeCSVFormulaCell(row.singleSentenceExcerpt),
                FilenameSanitizer.escapeCSVFormulaCell(row.relativePath),
                String(row.referenceCount),
                row.bodySHA256,
                FilenameSanitizer.escapeCSVFormulaCell(row.revision)
            ]
            lines.append(fields.map(rfc4180Quote).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Renders strict RFC 4180 UTF-8 sentence-level CSV grouped & sorted by Catalogue Scheme code ascending
    /// (`UNCLASSIFIED` last), then newest `updated_utc` descending, paragraph index, and sentence index.
    public static func renderSentenceCSV(units: [SentenceMemoryUnit], scheme: ClassificationScheme) -> String {
        let groups = SentenceContextExtractor.groupAndSort(units: units, scheme: scheme)
        var lines: [String] = [sentenceCSVHeader]

        for group in groups {
            for unit in group.units {
                let fields: [String] = [
                    unit.id,
                    unit.noteID.uuidString,
                    FilenameSanitizer.escapeCSVFormulaCell(unit.updatedUTC),
                    unit.classification.scheme.rawValue,
                    unit.classification.code,
                    FilenameSanitizer.escapeCSVFormulaCell(unit.classification.groupHeading),
                    unit.resolvedContextTier.rawValue,
                    String(unit.paragraphIndex + 1),
                    String(unit.sentenceIndex + 1),
                    FilenameSanitizer.escapeCSVFormulaCell(unit.sentenceText),
                    FilenameSanitizer.escapeCSVFormulaCell(unit.encapsulatedParagraphExcerpt),
                    FilenameSanitizer.escapeCSVFormulaCell(unit.analysisOrigin.displayLabel),
                    FilenameSanitizer.escapeCSVFormulaCell(unit.relativePath),
                    FilenameSanitizer.escapeCSVFormulaCell(unit.tags.joined(separator: ";"))
                ]
                lines.append(fields.map(rfc4180Quote).joined(separator: ","))
            }
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// Renders a disposable, regenerable Markdown overview (`AI memories/ai_memories_index.md`) organized first
    /// into sentence-level categorised/grouped/sorted AI memories (Tier 1 -> Tier 2 -> Tier 3 -> Tier 4 hierarchy)
    /// followed by the note-level catalogue summary table.
    public static func renderMarkdownIndex(rows: [MemoryCatalogRow], scheme: ClassificationScheme) -> String {
        let sorted = rows.sorted { $0.updatedUTC > $1.updatedUTC }
        let allSentenceUnits = sorted.flatMap(\.sentenceMemories)
        let groupedSentences = SentenceContextExtractor.groupAndSort(units: allSentenceUnits, scheme: scheme)

        var lines: [String] = [
            "# AI Memories Overview",
            "",
            "> Disposable, auto-generated Markdown index of your canonical `.md` memory notes (Catalogue Scheme: `\(scheme.rawValue)`, Notes: \(sorted.count), Sentence Memories: \(allSentenceUnits.count)). Analysis starts at the **sentence level** using the 4-tier context ladder: **Tier 1 Encapsulated Paragraph** -> **Tier 2 Surrounding Paragraphs** -> **Tier 3 Entire Note** -> **Tier 4 Entire Dataset**.",
            ""
        ]

        if sorted.isEmpty {
            lines.append("_No Markdown memory notes indexed yet. Add `.md` files to your Vault Finder folder or start a conversation._")
            lines.append("")
            return lines.joined(separator: "\n")
        }

        if !groupedSentences.isEmpty {
            lines.append("## Categorised & Grouped Sentence-Level AI Memories (`\(scheme.rawValue)`)")
            lines.append("")
            for group in groupedSentences {
                let headingTitle = group.groupHeading.isEmpty
                    ? group.code
                    : "\(group.code) — \(group.groupHeading)"
                lines.append("### \(headingTitle) (\(group.units.count))")
                lines.append("")
                lines.append("| Coord | Context Tier | Origin | Source Note | Sentence Memory | Tags |")
                lines.append("| :--- | :--- | :--- | :--- | :--- | :--- |")
                for unit in group.units {
                    let tagsText = unit.tags.isEmpty ? "—" : unit.tags.map { "#\($0)" }.joined(separator: " ")
                    let cols = [
                        unit.coordinateLabel,
                        unit.resolvedContextTier.displayLabel,
                        unit.analysisOrigin.displayLabel,
                        unit.noteTitle,
                        unit.sentenceText,
                        tagsText
                    ].map(escapeMarkdownTableCell)
                    lines.append("| " + cols.joined(separator: " | ") + " |")
                }
                lines.append("")
            }
        }

        lines.append("## Note-Level Catalogue Summary")
        lines.append("")
        lines.append("| Updated (UTC) | Code | Context Tier | Sentences | Title | Path | Tags | Summary |")
        lines.append("| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |")
        for row in sorted {
            let codeLabel = row.classification.groupHeading.isEmpty
                ? row.classification.code
                : "\(row.classification.code) — \(row.classification.groupHeading)"
            let tagsText = row.tags.isEmpty ? "—" : row.tags.map { "#\($0)" }.joined(separator: " ")
            let cols = [
                row.updatedUTC,
                codeLabel,
                row.resolvedContextTier.displayLabel,
                String(row.sentenceMemories.count),
                row.title,
                row.relativePath,
                tagsText,
                row.singleSentenceExcerpt
            ].map(escapeMarkdownTableCell)
            lines.append("| " + cols.joined(separator: " | ") + " |")
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// Writes the disposable Markdown overview `AI memories/ai_memories_index.md` atomically inside the vault folder.
    public static func exportDerivedMarkdownIndex(
        rows: [MemoryCatalogRow],
        scheme: ClassificationScheme,
        toVaultRoot vaultRootURL: URL
    ) throws -> URL {
        let folderURL = vaultRootURL.appendingPathComponent("AI memories", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let targetURL = folderURL.appendingPathComponent("ai_memories_index.md", isDirectory: false)
        let tempURL = folderURL.appendingPathComponent(".tmp-\(UUID().uuidString).md", isDirectory: false)

        let payload = renderMarkdownIndex(rows: rows, scheme: scheme)

        // Idempotent export: rewriting an unchanged overview bumps its mtime, which wakes the vault folder watcher,
        // which rescans and exports again — an endless write loop (worst on an empty vault).
        // The vault scan may have prepended frontmatter to the file, so compare bodies, not raw bytes.
        if let existingData = try? Data(contentsOf: targetURL),
           let existingText = String(data: existingData, encoding: .utf8) {
            let existingBody = ParsedVaultNote.hasLeadingFrontmatterFence(existingText)
                ? ParsedVaultNote.parse(existingText).body
                : existingText
            let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if trim(existingBody) == trim(payload) {
                return targetURL
            }
        }

        try Data(payload.utf8).write(to: tempURL, options: .atomic)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tempURL)
        } else {
            try FileManager.default.moveItem(at: tempURL, to: targetURL)
        }
        return targetURL
    }

    /// Writes optional disposable `AI memories/ai_memories_catalog.csv` atomically inside the vault folder.
    public static func exportDerivedCatalogCSV(rows: [MemoryCatalogRow], toVaultRoot vaultRootURL: URL) throws -> URL {
        let folderURL = vaultRootURL.appendingPathComponent("AI memories", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let targetURL = folderURL.appendingPathComponent("ai_memories_catalog.csv", isDirectory: false)
        let tempURL = folderURL.appendingPathComponent(".tmp-\(UUID().uuidString).csv", isDirectory: false)

        let payload = renderCSV(rows: rows)
        try Data(payload.utf8).write(to: tempURL, options: .atomic)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tempURL)
        } else {
            try FileManager.default.moveItem(at: tempURL, to: targetURL)
        }
        return targetURL
    }

    /// Writes optional disposable sentence-level `AI memories/ai_memories_sentences.csv` atomically inside the vault folder.
    public static func exportDerivedSentenceMemoriesCSV(
        units: [SentenceMemoryUnit],
        scheme: ClassificationScheme,
        toVaultRoot vaultRootURL: URL
    ) throws -> URL {
        let folderURL = vaultRootURL.appendingPathComponent("AI memories", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let targetURL = folderURL.appendingPathComponent("ai_memories_sentences.csv", isDirectory: false)
        let tempURL = folderURL.appendingPathComponent(".tmp-\(UUID().uuidString)-sentences.csv", isDirectory: false)

        let payload = renderSentenceCSV(units: units, scheme: scheme)
        try Data(payload.utf8).write(to: tempURL, options: .atomic)
        if FileManager.default.fileExists(atPath: targetURL.path) {
            _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tempURL)
        } else {
            try FileManager.default.moveItem(at: tempURL, to: targetURL)
        }
        return targetURL
    }

    private static func escapeMarkdownTableCell(_ field: String) -> String {
        field
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func rfc4180Quote(_ field: String) -> String {
        let sanitizedNewlines = field
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        if sanitizedNewlines.contains(",") || sanitizedNewlines.contains("\"") {
            let escaped = sanitizedNewlines.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        return sanitizedNewlines
    }
}
