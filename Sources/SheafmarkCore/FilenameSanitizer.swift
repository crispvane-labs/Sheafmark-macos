import Foundation

public enum FilenameSanitizer {
    private static let forbiddenCharacters = CharacterSet(charactersIn: ":?*\"<>|\\/")
        .union(.controlCharacters)

    private static let windowsReservedBaseNames: Set<String> = [
        "CON", "PRN", "AUX", "NUL",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"
    ]

    private static let crockfordAlphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    /// Produces a cross-OS-safe (macOS, iCloud Drive, Google Drive, Windows Explorer) NFC filename <= 120 UTF-8 bytes.
    public static func sanitizeFilename(
        _ raw: String,
        defaultExtension: String? = nil,
        existingLowercasedNames: Set<String> = []
    ) -> String {
        let nfc = raw.precomposedStringWithCanonicalMapping
        var cleanedScalars = String.UnicodeScalarView()
        for scalar in nfc.unicodeScalars {
            if forbiddenCharacters.contains(scalar) {
                cleanedScalars.append("-")
            } else {
                cleanedScalars.append(scalar)
            }
        }

        var candidate = String(cleanedScalars)
        while candidate.hasPrefix(".") || candidate.hasPrefix(" ") {
            candidate.removeFirst()
        }
        while candidate.hasSuffix(".") || candidate.hasSuffix(" ") {
            candidate.removeLast()
        }
        if candidate.isEmpty {
            candidate = "untitled"
        }

        let ext: String
        var stem: String
        if let defaultExtension, !defaultExtension.isEmpty {
            let normalizedExt = defaultExtension.hasPrefix(".") ? defaultExtension : ".\(defaultExtension)"
            if candidate.lowercased().hasSuffix(normalizedExt.lowercased()) {
                ext = String(candidate.suffix(normalizedExt.count))
                stem = String(candidate.dropLast(normalizedExt.count))
            } else {
                ext = normalizedExt
                stem = candidate
            }
        } else if let dotIdx = candidate.lastIndex(of: "."), dotIdx > candidate.startIndex {
            ext = String(candidate[dotIdx...])
            stem = String(candidate[..<dotIdx])
        } else {
            ext = ""
            stem = candidate
        }

        while stem.hasSuffix(".") || stem.hasSuffix(" ") {
            stem.removeLast()
        }
        if stem.isEmpty {
            stem = "untitled"
        }

        let baseCheck = stem.split(separator: ".").first.map(String.init)?.uppercased() ?? stem.uppercased()
        if windowsReservedBaseNames.contains(baseCheck) {
            stem = "note-\(stem)"
        }

        let maxByteBudget = 120
        let extBytes = ext.utf8.count
        let allowedStemBytes = max(16, maxByteBudget - extBytes - 6)
        stem = truncateUTF8(stem, maxBytes: allowedStemBytes)

        var finalName = stem + ext
        var counter = 2
        while existingLowercasedNames.contains(finalName.lowercased()) {
            let suffix = "-\(counter)"
            let trimmedStem = truncateUTF8(stem, maxBytes: max(8, allowedStemBytes - suffix.utf8.count))
            finalName = trimmedStem + suffix + ext
            counter += 1
        }
        return finalName
    }

    /// Rejects Zip-Slip / path-traversal segments (`..`, leading `/`, `\`, or > 240 chars).
    public static func isValidVaultRelativePath(_ relativePath: String) -> Bool {
        guard !relativePath.isEmpty,
              relativePath.count <= 240,
              !relativePath.hasPrefix("/"),
              !relativePath.contains("\\"),
              !relativePath.contains("\0") else {
            return false
        }
        let segments = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." {
                return false
            }
        }
        return true
    }

    /// Escapes leading spreadsheet formula triggers (`=`, `+`, `-`, `@`, control chars, or leading whitespace before triggers).
    public static func escapeCSVFormulaCell(_ value: String) -> String {
        needsCSVFormulaGuard(value) ? "'" + value : value
    }

    /// Tab / carriage return / line feed are formula triggers in their own right (OWASP CSV injection), and
    /// spreadsheets skip leading whitespace before evaluating `=`, `+`, `-`, `@`.
    private static func needsCSVFormulaGuard(_ value: String) -> Bool {
        guard let firstScalar = value.unicodeScalars.first else { return false }
        if firstScalar == "\t" || firstScalar == "\r" || firstScalar == "\n" {
            return true
        }
        if let firstVisible = value.first(where: { !$0.isWhitespace }) {
            return firstVisible == "=" || firstVisible == "+" || firstVisible == "-" || firstVisible == "@"
        }
        return false
    }

    /// Strips a single formula-guard leading apostrophe when reading back a Sheafmark-exported CSV cell.
    public static func unescapeCSVFormulaCell(_ value: String) -> String {
        guard value.count >= 2, value.first == "'" else { return value }
        let remainder = String(value.dropFirst())
        return needsCSVFormulaGuard(remainder) ? remainder : value
    }

    /// Generates a 26-character Crockford Base32 ULID string for monotonic frontmatter revisions.
    public static func generateULID(date: Date = Date()) -> String {
        var ms = UInt64(max(0, date.timeIntervalSince1970 * 1000.0))
        var timeChars = Array(repeating: Character("0"), count: 10)
        for idx in stride(from: 9, through: 0, by: -1) {
            timeChars[idx] = crockfordAlphabet[Int(ms & 0x1F)]
            ms >>= 5
        }
        var randomChars = Array(repeating: Character("0"), count: 16)
        for idx in 0..<16 {
            randomChars[idx] = crockfordAlphabet[Int.random(in: 0..<32)]
        }
        return String(timeChars + randomChars)
    }

    public static func iso8601UTC(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func truncateUTF8(_ input: String, maxBytes: Int) -> String {
        if input.utf8.count <= maxBytes { return input }
        var result = ""
        var usedBytes = 0
        for ch in input {
            let count = String(ch).utf8.count
            if usedBytes + count > maxBytes { break }
            result.append(ch)
            usedBytes += count
        }
        return result.isEmpty ? "note" : result
    }
}
