import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public struct SearchHit: Hashable, Identifiable, Sendable {
    public var id: String { "\(bundleId)::\(entryId)" }
    public let packId: String
    public let bundleId: String
    public let bundleURL: URL
    public let entryId: String
    public let headword: String
    public let langCode: String
    public let langName: String
    public let isShared: Bool
    public let matchedForm: String?
    public let bodyOffset: Int64
    public let bodySize: Int

    public init(
        packId: String,
        bundleId: String,
        bundleURL: URL,
        entryId: String,
        headword: String,
        langCode: String,
        langName: String,
        isShared: Bool,
        matchedForm: String?,
        bodyOffset: Int64,
        bodySize: Int
    ) {
        self.packId = packId
        self.bundleId = bundleId
        self.bundleURL = bundleURL
        self.entryId = entryId
        self.headword = headword
        self.langCode = langCode
        self.langName = langName
        self.isShared = isShared
        self.matchedForm = matchedForm
        self.bodyOffset = bodyOffset
        self.bodySize = bodySize
    }
}

public struct RenderedEntry: Hashable, Sendable {
    public let hit: SearchHit
    public let innerHTML: String

    public init(hit: SearchHit, innerHTML: String) {
        self.hit = hit
        self.innerHTML = innerHTML
    }
}

/// Offline search and reference lookup across installed Word Origins packs via each bundle's
/// `Contents/Resources/search.sqlite` and `Body.data`.
public enum SearchIndexReader {
    /// Diacritic-stripped, lowercased lookup key matching `pack_build.py:fold_key`.
    public static func foldKey(_ text: String) -> String {
        let decomposed = text.lowercased().decomposedStringWithCanonicalMapping
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(decomposed.unicodeScalars.count)
        for scalar in decomposed.unicodeScalars {
            if scalar.properties.generalCategory != .nonspacingMark {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    private static func prefixUpperBound(_ prefix: String) -> String {
        guard !prefix.isEmpty else { return "\u{10FFFF}" }
        var scalars = Array(prefix.unicodeScalars)
        while let last = scalars.popLast() {
            if let next = UnicodeScalar(last.value + 1) {
                scalars.append(next)
                return String(String.UnicodeScalarView(scalars))
            }
        }
        return prefix + "\u{10FFFF}"
    }

    /// Searches across all provided installed packs, ranking exact matches first, then prefix matches and inflected forms.
    public static func search(
        query: String,
        in packs: [InstalledPackInfo],
        limit: Int = 50
    ) -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let folded = foldKey(trimmed)
        let upper = prefixUpperBound(folded)

        var collected: [SearchHit] = []
        var seen = Set<String>()

        for pack in packs {
            let dbURL = pack.bundleURL.appendingPathComponent("Contents/Resources/search.sqlite")
            guard FileManager.default.fileExists(atPath: dbURL.path) else { continue }
            let hits = queryPackDB(
                dbURL: dbURL,
                pack: pack,
                folded: folded,
                upper: upper,
                perPackLimit: limit
            )
            for hit in hits {
                if seen.insert(hit.id).inserted {
                    collected.append(hit)
                }
            }
        }

        return collected.sorted { a, b in
            let aExact = foldKey(a.headword) == folded && a.matchedForm == nil
            let bExact = foldKey(b.headword) == folded && b.matchedForm == nil
            if aExact != bExact { return aExact }
            if (a.matchedForm == nil) != (b.matchedForm == nil) { return a.matchedForm == nil }
            if a.headword.count != b.headword.count { return a.headword.count < b.headword.count }
            return a.headword.localizedCaseInsensitiveCompare(b.headword) == .orderedAscending
        }
        .prefix(limit)
        .map { $0 }
    }

    /// Resolves an exact `x-dictionary:r:<entryId>:<bundleId>` reference inside installed packs.
    public static func lookupReference(
        entryId: String,
        bundleId: String,
        in packs: [InstalledPackInfo]
    ) -> SearchHit? {
        guard let pack = packs.first(where: { $0.receipt.bundleId == bundleId }) else {
            return nil
        }
        let dbURL = pack.bundleURL.appendingPathComponent("Contents/Resources/search.sqlite")
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return nil
        }
        defer { sqlite3_close(db) }

        let sql = """
            SELECT id, headword, lang_code, lang_name, is_shared, body_offset, body_size
            FROM entries WHERE id = ? LIMIT 1
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_text(stmt, 1, entryId, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readHitRow(stmt: stmt, pack: pack, matchedForm: nil)
    }

    /// Loads and strips `<d:entry>` wrapper so HTML renders identically to Dictionary.app with `WordOrigins.css`.
    public static func loadRenderedEntry(for hit: SearchHit) throws -> RenderedEntry {
        let bodyURL = hit.bundleURL.appendingPathComponent("Contents/Resources/Body.data")
        let rawXML = try BodyDataReader.readEntryXML(
            from: bodyURL,
            bodyOffset: hit.bodyOffset,
            expectedRecordSize: hit.bodySize
        )
        let inner = stripEntryWrapper(rawXML)
        return RenderedEntry(hit: hit, innerHTML: inner)
    }

    /// Removes the outer `<d:entry ...>...</d:entry>` and `<d:index .../>` tags for clean WKWebView HTML rendering.
    public static func stripEntryWrapper(_ xml: String) -> String {
        var result = xml
        if let openEnd = result.range(of: ">") {
            let prefix = result[..<openEnd.upperBound]
            if prefix.contains("<d:entry") {
                result = String(result[openEnd.upperBound...])
            }
        }
        if let closeRange = result.range(of: "</d:entry>", options: .backwards) {
            result.removeSubrange(closeRange)
        }
        // Strip <d:index .../> tags if present
        while let idxStart = result.range(of: "<d:index"),
              let idxEnd = result.range(of: "/>", range: idxStart.lowerBound..<result.endIndex) {
            result.removeSubrange(idxStart.lowerBound..<idxEnd.upperBound)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func queryPackDB(
        dbURL: URL,
        pack: InstalledPackInfo,
        folded: String,
        upper: String,
        perPackLimit: Int
    ) -> [SearchHit] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return []
        }
        defer { sqlite3_close(db) }

        var results: [SearchHit] = []
        var seenEntries = Set<String>()

        // 1. Direct headword prefix matches (preferring top-level shared entries over split sub-entries)
        let headwordSQL = """
            SELECT id, headword, lang_code, lang_name, is_shared, body_offset, body_size
            FROM entries
            WHERE fold >= ? AND fold < ?
              AND (is_shared = 1 OR id NOT IN (
                   SELECT e2.id FROM entries e2
                   JOIN entries s ON s.headword = e2.headword AND s.is_shared = 1
                   WHERE e2.is_shared = 0
              ))
            ORDER BY (fold = ?) DESC, length(headword) ASC, headword ASC
            LIMIT ?
            """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, headwordSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, folded, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 2, upper, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_text(stmt, 3, folded, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            sqlite3_bind_int(stmt, 4, Int32(perPackLimit))

            while sqlite3_step(stmt) == SQLITE_ROW {
                let hit = readHitRow(stmt: stmt, pack: pack, matchedForm: nil)
                if seenEntries.insert(hit.entryId).inserted {
                    results.append(hit)
                }
            }
        }

        // 2. Inflected form matches (e.g. searching "intercedere" finds Latin "intercedo")
        if results.count < perPackLimit {
            let formSQL = """
                SELECT e.id, e.headword, e.lang_code, e.lang_name, e.is_shared, e.body_offset, e.body_size, f.form
                FROM forms f
                JOIN entries e ON e.id = f.entry_id
                WHERE f.fold >= ? AND f.fold < ?
                ORDER BY (f.fold = ?) DESC, length(f.form) ASC
                LIMIT ?
                """
            var fstmt: OpaquePointer?
            if sqlite3_prepare_v2(db, formSQL, -1, &fstmt, nil) == SQLITE_OK, let fstmt {
                defer { sqlite3_finalize(fstmt) }
                sqlite3_bind_text(fstmt, 1, folded, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(fstmt, 2, upper, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_text(fstmt, 3, folded, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                sqlite3_bind_int(fstmt, 4, Int32(max(1, perPackLimit - results.count)))

                while sqlite3_step(fstmt) == SQLITE_ROW {
                    let form = sqlite3_column_text(fstmt, 7).map { String(cString: $0) }
                    let hit = readHitRow(stmt: fstmt, pack: pack, matchedForm: form)
                    if seenEntries.insert(hit.entryId).inserted {
                        results.append(hit)
                    }
                }
            }
        }

        return results
    }

    private static func readHitRow(
        stmt: OpaquePointer,
        pack: InstalledPackInfo,
        matchedForm: String?
    ) -> SearchHit {
        let entryId = String(cString: sqlite3_column_text(stmt, 0))
        let headword = String(cString: sqlite3_column_text(stmt, 1))
        let langCode = String(cString: sqlite3_column_text(stmt, 2))
        let langName = String(cString: sqlite3_column_text(stmt, 3))
        let isShared = sqlite3_column_int(stmt, 4) != 0
        let bodyOffset = sqlite3_column_int64(stmt, 5)
        let bodySize = Int(sqlite3_column_int(stmt, 6))
        return SearchHit(
            packId: pack.receipt.packId,
            bundleId: pack.receipt.bundleId,
            bundleURL: pack.bundleURL,
            entryId: entryId,
            headword: headword,
            langCode: langCode,
            langName: langName,
            isShared: isShared,
            matchedForm: matchedForm,
            bodyOffset: bodyOffset,
            bodySize: bodySize
        )
    }
}
