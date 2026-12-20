import Foundation
import SQLite3
import CryptoKit
import Darwin

public struct IndexedNoteRecord: Sendable, Equatable {
    public let noteID: UUID
    public let relativePath: String
    public let folderPath: String
    public let title: String
    public let updatedUTC: String
    public let fileSize: Int64
    public let mtimeEpoch: Int64
    public let bodySHA256: String
    public let revision: String
    public let pinned: Bool
    public let cloudPrivate: Bool
    public let referenceCount: Int
    public let tags: [String]
    public let headers: [String]
    public let searchableBody: String

    public init(
        noteID: UUID,
        relativePath: String,
        folderPath: String,
        title: String,
        updatedUTC: String,
        fileSize: Int64,
        mtimeEpoch: Int64,
        bodySHA256: String,
        revision: String,
        pinned: Bool,
        cloudPrivate: Bool,
        referenceCount: Int,
        tags: [String] = [],
        headers: [String] = [],
        searchableBody: String = ""
    ) {
        self.noteID = noteID
        self.relativePath = relativePath
        self.folderPath = folderPath
        self.title = title
        self.updatedUTC = updatedUTC
        self.fileSize = fileSize
        self.mtimeEpoch = mtimeEpoch
        self.bodySHA256 = bodySHA256
        self.revision = revision
        self.pinned = pinned
        self.cloudPrivate = cloudPrivate
        self.referenceCount = referenceCount
        self.tags = tags
        self.headers = headers
        self.searchableBody = searchableBody
    }

    public var searchDocument: SearchDocument {
        SearchDocument(
            title: title,
            headers: headers,
            body: searchableBody,
            relativePath: relativePath,
            tags: tags,
            updatedUTC: updatedUTC,
            pinned: pinned,
            cloudPrivate: cloudPrivate
        )
    }
}

public struct VaultScanReport: Sendable, Equatable {
    public let indexedOrUpdatedCount: Int
    public let unchangedSkippedHashCount: Int
    public let skippedCloudOnlyStubCount: Int
    public let removedStaleCount: Int
}

public struct RetrievedPassageHit: Sendable, Equatable {
    public let noteID: UUID
    public let title: String
    public let relativePath: String
    public let updatedUTC: String
    public let passageText: String
}

public enum VaultIndexError: Error, Equatable, Sendable {
    case indexInsideVaultForbidden
    case sqliteFailure(String)
}

private final class SQLiteConnectionBox: @unchecked Sendable {
    let handle: OpaquePointer

    init(handle: OpaquePointer) {
        self.handle = handle
    }

    deinit {
        sqlite3_close(handle)
    }
}

/// Container-isolated SQLite FTS5 (`unicode61` + `trigram`) index and cloud-stub-safe `size + mtime` scanner.
public actor VaultIndexActor {
    public let vaultRootURL: URL
    public let databaseURL: URL
    private let connection: SQLiteConnectionBox
    private var db: OpaquePointer? { connection.handle }

    public init(vaultRootURL: URL, databaseURL: URL) throws {
        let stdVault = vaultRootURL.standardizedFileURL.path
        let stdDB = databaseURL.standardizedFileURL.path
        if stdDB == stdVault || stdDB.hasPrefix(stdVault + "/") {
            throw VaultIndexError.indexInsideVaultForbidden
        }
        self.vaultRootURL = vaultRootURL
        self.databaseURL = databaseURL

        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        var handle: OpaquePointer?
        if sqlite3_open_v2(
            databaseURL.path,
            &handle,
            SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let handle { sqlite3_close(handle) }
            throw VaultIndexError.sqliteFailure(msg)
        }
        guard let validHandle = handle else {
            throw VaultIndexError.sqliteFailure("SQLite handle was nil")
        }
        try Self.bootstrapSchema(on: validHandle)
        self.connection = SQLiteConnectionBox(handle: validHandle)
    }

    /// Scans local vault metadata (`size + mtime` first), skipping cloud-only unhydrated stubs (`.icloud` / `SF_DATALESS`).
    public func scanVault() throws -> VaultScanReport {
        let existingByPath = try fetchAllRecordsByPath()
        let existingByID = Dictionary(uniqueKeysWithValues: existingByPath.values.map { ($0.noteID, $0) })

        var seenNoteIDs: Set<UUID> = []
        var updatedCount = 0
        var unchangedCount = 0
        var cloudStubCount = 0

        let fm = FileManager.default
        let resourceKeys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isDirectoryKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey
        ]

        let rootPath = vaultRootURL.standardizedFileURL.path
        // Folder-level `cloud_private: true` lives in `<folder>/_project.md`. Resolve every sealed folder up front so each
        // note's indexed privacy flag is its own flag OR any sealed ancestor folder (retrieval, AI memories, and Deep
        // Research all filter on the indexed flag, including when the user is chatting from a different folder).
        let sealedFolderPaths = Self.collectSealedFolderPaths(vaultRootURL: vaultRootURL, rootPath: rootPath)
        if let enumerator = fm.enumerator(
            at: vaultRootURL,
            includingPropertiesForKeys: Array(resourceKeys),
            options: []
        ) {
            while let itemURL = enumerator.nextObject() as? URL {
                let name = itemURL.lastPathComponent
                if name.hasSuffix(".icloud") {
                    cloudStubCount += 1
                    continue
                }
                if name.hasPrefix(".") {
                    if (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard itemURL.pathExtension.lowercased() == "md" else { continue }

                if Self.isCloudOnlyStub(url: itemURL) {
                    cloudStubCount += 1
                    continue
                }

                guard let values = try? itemURL.resourceValues(forKeys: resourceKeys),
                      values.isRegularFile == true else { continue }

                let stdFile = itemURL.standardizedFileURL.path
                guard stdFile.hasPrefix(rootPath + "/") else { continue }
                let relPath = String(stdFile.dropFirst(rootPath.count + 1))

                // Skip the disposable generated Markdown overview so it never self-indexes or triggers rescan loops.
                if relPath == MemoryCatalogExporter.derivedMarkdownIndexRelativePath {
                    continue
                }

                let size = Int64(values.fileSize ?? 0)
                let mtime = Int64((values.contentModificationDate ?? Date(timeIntervalSince1970: 0)).timeIntervalSince1970)

                let folderPathForPrivacy = (relPath as NSString).deletingLastPathComponent
                let inheritsFolderSeal = Self.isInsideSealedFolder(
                    folderPath: folderPathForPrivacy,
                    sealedFolderPaths: sealedFolderPaths
                )

                // The size + mtime fast path is only safe while the cached privacy flag still agrees with the current
                // folder seals; otherwise re-read the note so sealing/unsealing a folder takes effect immediately.
                if let cached = existingByPath[relPath],
                   cached.fileSize == size,
                   cached.mtimeEpoch == mtime,
                   cached.cloudPrivate == inheritsFolderSeal,
                   (!cached.searchableBody.isEmpty || size == 0) {
                    seenNoteIDs.insert(cached.noteID)
                    unchangedCount += 1
                    continue
                }

                // Read and hash body ONLY for locally resident changed files. Skip unreadable or non-UTF-8 files
                // individually so a single damaged file never aborts indexing or stale-row cleanup for the whole vault.
                guard let rawText = try? String(contentsOf: itemURL, encoding: .utf8) else {
                    if let cached = existingByPath[relPath] {
                        seenNoteIDs.insert(cached.noteID)
                    }
                    continue
                }
                let parsed = ParsedVaultNote.parse(rawText)

                // Preserve or persist frontmatter UUID if file lacked frontmatter on disk.
                var finalSize = size
                var finalMtime = mtime
                if !ParsedVaultNote.hasLeadingFrontmatterFence(rawText) {
                    if (try? Data(parsed.renderMarkdown().utf8).write(to: itemURL, options: .atomic)) != nil {
                        var uncachedURL = URL(fileURLWithPath: itemURL.path)
                        uncachedURL.removeAllCachedResourceValues()
                        if let refreshed = try? uncachedURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
                            finalSize = Int64(refreshed.fileSize ?? Int(size))
                            finalMtime = Int64((refreshed.contentModificationDate ?? Date(timeIntervalSince1970: TimeInterval(mtime))).timeIntervalSince1970)
                        }
                    }
                }

                let bodyDigest = SHA256.hash(data: Data(parsed.body.utf8))
                    .map { String(format: "%02x", $0) }
                    .joined()

                if let priorSameID = existingByID[parsed.frontmatter.id],
                   priorSameID.bodySHA256 == bodyDigest,
                   priorSameID.relativePath != relPath {
                    // Pure file rename or folder move: keep note_id and update paths without re-chunking unchanged text if identical.
                }

                let title = Self.inferTitle(from: parsed.body, fallbackFilename: itemURL.deletingPathExtension().lastPathComponent)
                let folderPath = (relPath as NSString).deletingLastPathComponent
                let extractedTags = MarkdownTagExtractor.extractTags(fromRawMarkdown: rawText, body: parsed.body)
                let extractedHeaders = MarkdownTagExtractor.extractHeaders(fromBody: parsed.body)
                let record = IndexedNoteRecord(
                    noteID: parsed.frontmatter.id,
                    relativePath: relPath,
                    folderPath: folderPath.isEmpty ? "." : folderPath,
                    title: title,
                    updatedUTC: parsed.frontmatter.updatedUTC,
                    fileSize: finalSize,
                    mtimeEpoch: finalMtime,
                    bodySHA256: bodyDigest,
                    revision: parsed.frontmatter.revision,
                    pinned: parsed.frontmatter.pinned,
                    cloudPrivate: parsed.frontmatter.cloudPrivate || inheritsFolderSeal,
                    referenceCount: 0,
                    tags: extractedTags,
                    headers: extractedHeaders,
                    searchableBody: parsed.body
                )

                try upsertNoteAndPassages(record: record, body: parsed.body)
                seenNoteIDs.insert(record.noteID)
                updatedCount += 1
            }
        }

        var removedCount = 0
        for oldID in existingByID.keys where !seenNoteIDs.contains(oldID) {
            try deleteNote(noteID: oldID)
            removedCount += 1
        }

        return VaultScanReport(
            indexedOrUpdatedCount: updatedCount,
            unchangedSkippedHashCount: unchangedCount,
            skippedCloudOnlyStubCount: cloudStubCount,
            removedStaleCount: removedCount
        )
    }

    public func deleteNote(noteID: UUID) throws {
        let idStr = noteID.uuidString
        try execParameterized("DELETE FROM notes_meta WHERE note_id = ?1;", binds: [idStr])
        try execParameterized("DELETE FROM passages_fts_unicode WHERE note_id = ?1;", binds: [idStr])
        try execParameterized("DELETE FROM passages_fts_trigram WHERE note_id = ?1;", binds: [idStr])
    }

    public func allIndexedNotes() throws -> [IndexedNoteRecord] {
        let map = try fetchAllRecordsByPath()
        return map.values.sorted { $0.updatedUTC > $1.updatedUTC }
    }

    /// Evaluates the full Tockslip/Google Boolean AST (including `has:tag`, `-has:tag`, `is:untagged`, `tag:`, `OR`, `-`, `( )`, `AROUND(N)`, dates, headers, and paths)
    /// strictly in volatile memory over indexed notes without persisting search history.
    public func searchNotes(query: ParsedSearchQuery, includeCloudPrivate: Bool = true, limit: Int = 200) throws -> [IndexedNoteRecord] {
        let all = try allIndexedNotes()
        var matches: [IndexedNoteRecord] = []
        let cap = max(1, limit)
        for record in all {
            if !includeCloudPrivate && record.cloudPrivate {
                continue
            }
            if query.matches(record.searchDocument) {
                matches.append(record)
                if matches.count >= cap {
                    break
                }
            }
        }
        return matches
    }

    /// Searches indexed passages using the full Boolean AST (supporting tag/untagged, nested Boolean groups, CJK, and proximity)
    /// while returning best matching passages from FTS5 or note excerpts.
    public func search(query: ParsedSearchQuery, includeCloudPrivate: Bool = true, limit: Int = 20) throws -> [RetrievedPassageHit] {
        let matchedNotes = try searchNotes(query: query, includeCloudPrivate: includeCloudPrivate, limit: max(limit, 50))
        guard !matchedNotes.isEmpty else { return [] }

        let matchedByID = Dictionary(uniqueKeysWithValues: matchedNotes.map { ($0.noteID, $0) })
        let useTrigram = Self.containsCJK(query.rawInput)
        let tableName = useTrigram ? "passages_fts_trigram" : "passages_fts_unicode"

        var hits: [RetrievedPassageHit] = []
        var coveredNoteIDs: Set<UUID> = []

        if let ftsExpr = useTrigram ? query.trigramSubstringQuery : query.fts5MatchExpression,
           !ftsExpr.isEmpty,
           let db {
            let sql = """
            SELECT m.note_id, m.title, m.relative_path, m.updated_utc, f.passage_text
            FROM \(tableName) f
            JOIN notes_meta m ON m.note_id = f.note_id
            WHERE \(tableName) MATCH ?1
            ORDER BY m.updated_utc DESC
            LIMIT \(max(1, limit * 3));
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                sqlite3_bind_text(stmt, 1, ftsExpr, -1, transient)

                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let idC = sqlite3_column_text(stmt, 0),
                          let titleC = sqlite3_column_text(stmt, 1),
                          let pathC = sqlite3_column_text(stmt, 2),
                          let updC = sqlite3_column_text(stmt, 3),
                          let passC = sqlite3_column_text(stmt, 4),
                          let uuid = UUID(uuidString: String(cString: idC)),
                          matchedByID[uuid] != nil else {
                        continue
                    }
                    let passage = String(cString: passC)
                    hits.append(
                        RetrievedPassageHit(
                            noteID: uuid,
                            title: String(cString: titleC),
                            relativePath: String(cString: pathC),
                            updatedUTC: String(cString: updC),
                            passageText: passage
                        )
                    )
                    coveredNoteIDs.insert(uuid)
                    if hits.count >= max(1, limit) {
                        return hits
                    }
                }
            }
        }

        // Fill remaining hits for metadata/tag/untagged/OR-branch matches that FTS5 alone didn't return.
        for record in matchedNotes where !coveredNoteIDs.contains(record.noteID) {
            let firstChunk = Self.chunkIntoPassages(record.searchableBody).first ?? ""
            hits.append(
                RetrievedPassageHit(
                    noteID: record.noteID,
                    title: record.title,
                    relativePath: record.relativePath,
                    updatedUTC: record.updatedUTC,
                    passageText: firstChunk
                )
            )
            if hits.count >= max(1, limit) {
                break
            }
        }
        return hits
    }

    /// Returns the vault-relative folder paths (`"."` for the vault root) whose `_project.md` declares `cloud_private: true`.
    /// A `_project.md` that exists but cannot be read (or is an unhydrated cloud stub) is treated as sealed (fail-closed).
    static func collectSealedFolderPaths(vaultRootURL: URL, rootPath: String) -> Set<String> {
        var sealed: Set<String> = []
        guard let enumerator = FileManager.default.enumerator(
            at: vaultRootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else {
            return sealed
        }
        while let itemURL = enumerator.nextObject() as? URL {
            let name = itemURL.lastPathComponent
            if name.hasPrefix(".") {
                if (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard name == "_project.md" else { continue }
            let stdFile = itemURL.standardizedFileURL.path
            guard stdFile.hasPrefix(rootPath + "/") else { continue }
            let relPath = String(stdFile.dropFirst(rootPath.count + 1))
            let folder = (relPath as NSString).deletingLastPathComponent
            let folderKey = folder.isEmpty ? "." : folder
            if isCloudOnlyStub(url: itemURL) {
                sealed.insert(folderKey)
                continue
            }
            guard let rawText = try? String(contentsOf: itemURL, encoding: .utf8) else {
                sealed.insert(folderKey)
                continue
            }
            if ParsedVaultNote.parse(rawText).frontmatter.cloudPrivate {
                sealed.insert(folderKey)
            }
        }
        return sealed
    }

    /// `true` when `folderPath` (vault-relative, `""`/`"."` for the root) is a sealed folder or sits beneath one.
    static func isInsideSealedFolder(folderPath: String, sealedFolderPaths: Set<String>) -> Bool {
        guard !sealedFolderPaths.isEmpty else { return false }
        if sealedFolderPaths.contains(".") { return true }
        var cursor = folderPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cursor == "." { cursor = "" }
        while !cursor.isEmpty {
            if sealedFolderPaths.contains(cursor) { return true }
            guard let slashIdx = cursor.lastIndex(of: "/") else { break }
            cursor = String(cursor[..<slashIdx])
        }
        return false
    }

    public static func isCloudOnlyStub(url: URL) -> Bool {
        if url.lastPathComponent.hasSuffix(".icloud") {
            return true
        }
        if let vals = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
           vals.isUbiquitousItem == true,
           let status = vals.ubiquitousItemDownloadingStatus,
           status != .current {
            return true
        }
        var st = stat()
        if lstat(url.path, &st) == 0 {
            let sfDataless: UInt32 = 0x4000_0000
            if (st.st_flags & sfDataless) != 0 {
                return true
            }
        }
        return false
    }

    private static func bootstrapSchema(on handle: OpaquePointer) throws {
        let schemaSQL = """
        CREATE TABLE IF NOT EXISTS notes_meta (
            note_id TEXT PRIMARY KEY,
            relative_path TEXT NOT NULL,
            folder_path TEXT NOT NULL,
            title TEXT NOT NULL,
            updated_utc TEXT NOT NULL,
            file_size INTEGER NOT NULL,
            mtime_epoch INTEGER NOT NULL,
            body_sha256 TEXT NOT NULL,
            revision TEXT NOT NULL,
            pinned INTEGER NOT NULL,
            cloud_private INTEGER NOT NULL,
            reference_count INTEGER NOT NULL,
            tags_csv TEXT NOT NULL DEFAULT '',
            headers_text TEXT NOT NULL DEFAULT '',
            body_text TEXT NOT NULL DEFAULT ''
        );
        CREATE VIRTUAL TABLE IF NOT EXISTS passages_fts_unicode USING fts5(
            note_id UNINDEXED,
            title,
            relative_path,
            passage_text,
            tokenize = 'unicode61'
        );
        CREATE VIRTUAL TABLE IF NOT EXISTS passages_fts_trigram USING fts5(
            note_id UNINDEXED,
            title,
            relative_path,
            passage_text,
            tokenize = 'trigram'
        );
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, schemaSQL, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "schema bootstrap failed"
            sqlite3_free(errMsg)
            sqlite3_close(handle)
            throw VaultIndexError.sqliteFailure(msg)
        }

        // Idempotent migration for existing container SQLite indices created prior to tag/header/body columns.
        let migrations = [
            "ALTER TABLE notes_meta ADD COLUMN tags_csv TEXT NOT NULL DEFAULT '';",
            "ALTER TABLE notes_meta ADD COLUMN headers_text TEXT NOT NULL DEFAULT '';",
            "ALTER TABLE notes_meta ADD COLUMN body_text TEXT NOT NULL DEFAULT '';"
        ]
        for migrationSQL in migrations {
            var migErr: UnsafeMutablePointer<CChar>?
            if sqlite3_exec(handle, migrationSQL, nil, nil, &migErr) != SQLITE_OK {
                sqlite3_free(migErr)
            }
        }
    }

    private func upsertNoteAndPassages(record: IndexedNoteRecord, body: String) throws {
        try execRaw("BEGIN IMMEDIATE TRANSACTION;")
        do {
            let idStr = record.noteID.uuidString
            try execParameterized("DELETE FROM passages_fts_unicode WHERE note_id = ?1;", binds: [idStr])
            try execParameterized("DELETE FROM passages_fts_trigram WHERE note_id = ?1;", binds: [idStr])
            try execParameterized("DELETE FROM notes_meta WHERE note_id = ?1 OR relative_path = ?2;", binds: [idStr, record.relativePath])

            guard let db else { throw VaultIndexError.sqliteFailure("Closed") }
            let metaSQL = """
            INSERT INTO notes_meta (
                note_id, relative_path, folder_path, title, updated_utc,
                file_size, mtime_epoch, body_sha256, revision, pinned, cloud_private, reference_count,
                tags_csv, headers_text, body_text
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, metaSQL, -1, &stmt, nil) == SQLITE_OK else {
                throw VaultIndexError.sqliteFailure(String(cString: sqlite3_errmsg(db)))
            }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            let tagsCSV = record.tags.joined(separator: "\n")
            let headersJoined = record.headers.joined(separator: "\n")
            sqlite3_bind_text(stmt, 1, idStr, -1, transient)
            sqlite3_bind_text(stmt, 2, record.relativePath, -1, transient)
            sqlite3_bind_text(stmt, 3, record.folderPath, -1, transient)
            sqlite3_bind_text(stmt, 4, record.title, -1, transient)
            sqlite3_bind_text(stmt, 5, record.updatedUTC, -1, transient)
            sqlite3_bind_int64(stmt, 6, record.fileSize)
            sqlite3_bind_int64(stmt, 7, record.mtimeEpoch)
            sqlite3_bind_text(stmt, 8, record.bodySHA256, -1, transient)
            sqlite3_bind_text(stmt, 9, record.revision, -1, transient)
            sqlite3_bind_int(stmt, 10, record.pinned ? 1 : 0)
            sqlite3_bind_int(stmt, 11, record.cloudPrivate ? 1 : 0)
            sqlite3_bind_int(stmt, 12, Int32(record.referenceCount))
            sqlite3_bind_text(stmt, 13, tagsCSV, -1, transient)
            sqlite3_bind_text(stmt, 14, headersJoined, -1, transient)
            sqlite3_bind_text(stmt, 15, body, -1, transient)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw VaultIndexError.sqliteFailure(String(cString: sqlite3_errmsg(db)))
            }

            let chunks = Self.chunkIntoPassages(body)
            for chunk in chunks {
                try execParameterized(
                    "INSERT INTO passages_fts_unicode (note_id, title, relative_path, passage_text) VALUES (?1, ?2, ?3, ?4);",
                    binds: [idStr, record.title, record.relativePath, chunk]
                )
                try execParameterized(
                    "INSERT INTO passages_fts_trigram (note_id, title, relative_path, passage_text) VALUES (?1, ?2, ?3, ?4);",
                    binds: [idStr, record.title, record.relativePath, chunk]
                )
            }
            try execRaw("COMMIT;")
        } catch {
            try? execRaw("ROLLBACK;")
            throw error
        }
    }

    private func fetchAllRecordsByPath() throws -> [String: IndexedNoteRecord] {
        guard let db else { throw VaultIndexError.sqliteFailure("Closed") }
        let sql = """
        SELECT note_id, relative_path, folder_path, title, updated_utc,
               file_size, mtime_epoch, body_sha256, revision, pinned, cloud_private, reference_count,
               tags_csv, headers_text, body_text
        FROM notes_meta;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw VaultIndexError.sqliteFailure(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }

        var out: [String: IndexedNoteRecord] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idC = sqlite3_column_text(stmt, 0),
                  let pathC = sqlite3_column_text(stmt, 1),
                  let folderC = sqlite3_column_text(stmt, 2),
                  let titleC = sqlite3_column_text(stmt, 3),
                  let updC = sqlite3_column_text(stmt, 4),
                  let shaC = sqlite3_column_text(stmt, 7),
                  let revC = sqlite3_column_text(stmt, 8),
                  let uuid = UUID(uuidString: String(cString: idC)) else {
                continue
            }
            let rel = String(cString: pathC)
            let tagsRaw = sqlite3_column_text(stmt, 12).map { String(cString: $0) } ?? ""
            let headersRaw = sqlite3_column_text(stmt, 13).map { String(cString: $0) } ?? ""
            let bodyText = sqlite3_column_text(stmt, 14).map { String(cString: $0) } ?? ""
            let tagsList = tagsRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            let headersList = headersRaw.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            out[rel] = IndexedNoteRecord(
                noteID: uuid,
                relativePath: rel,
                folderPath: String(cString: folderC),
                title: String(cString: titleC),
                updatedUTC: String(cString: updC),
                fileSize: sqlite3_column_int64(stmt, 5),
                mtimeEpoch: sqlite3_column_int64(stmt, 6),
                bodySHA256: String(cString: shaC),
                revision: String(cString: revC),
                pinned: sqlite3_column_int(stmt, 9) != 0,
                cloudPrivate: sqlite3_column_int(stmt, 10) != 0,
                referenceCount: Int(sqlite3_column_int(stmt, 11)),
                tags: tagsList,
                headers: headersList,
                searchableBody: bodyText
            )
        }
        return out
    }

    private func execRaw(_ sql: String) throws {
        guard let db else { throw VaultIndexError.sqliteFailure("Closed") }
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "exec failed"
            sqlite3_free(errMsg)
            throw VaultIndexError.sqliteFailure(msg)
        }
    }

    private func execParameterized(_ sql: String, binds: [String]) throws {
        guard let db else { throw VaultIndexError.sqliteFailure("Closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw VaultIndexError.sqliteFailure(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, val) in binds.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), val, -1, transient)
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw VaultIndexError.sqliteFailure(String(cString: sqlite3_errmsg(db)))
        }
    }

    private static func chunkIntoPassages(_ body: String, targetCharacters: Int = 1200) -> [String] {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return [""] }
        let paragraphs = trimmed.components(separatedBy: "\n\n")
        var chunks: [String] = []
        var current = ""
        for para in paragraphs {
            if current.isEmpty {
                current = para
            } else if current.count + para.count + 2 <= targetCharacters {
                current += "\n\n" + para
            } else {
                chunks.append(current)
                current = para
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    private static func inferTitle(from body: String, fallbackFilename: String) -> String {
        for line in body.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                let candidate = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty { return candidate }
            }
        }
        return fallbackFilename
    }

    private static func containsCJK(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) ||
               (0x3040...0x30FF).contains(v) ||
               (0xAC00...0xD7AF).contains(v) {
                return true
            }
        }
        return false
    }
}
