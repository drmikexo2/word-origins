import SQLite3
import XCTest
import zlib
@testable import WordOriginsCore

final class ReaderTests: XCTestCase {
    private func compressZlib(_ input: Data) -> Data {
        var destLen = compressBound(uLong(input.count))
        var dest = Data(count: Int(destLen))
        let status = dest.withUnsafeMutableBytes { outBuf in
            input.withUnsafeBytes { inBuf in
                compress2(
                    outBuf.bindMemory(to: Bytef.self).baseAddress,
                    &destLen,
                    inBuf.bindMemory(to: Bytef.self).baseAddress,
                    uLong(input.count),
                    Z_DEFAULT_COMPRESSION
                )
            }
        }
        precondition(status == Z_OK)
        dest.count = Int(destLen)
        return dest
    }

    private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    func testBodyDataReaderAndSearchIndexReaderEndToEnd() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wo-reader-\(UUID().uuidString)", isDirectory: true)
        let bundle = root.appendingPathComponent("Word Origins — Latin.dictionary", isDirectory: true)
        let resources = bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let xml = #"<d:entry id="e08dd51e3bac5" d:title="līmes"><d:index d:value="līmes"/><div class="language-entry"><b class="headword">līmes</b> <span class="language">Latin</span><p>boundary, path</p></div></d:entry>"#
        let xmlData = Data(xml.utf8)
        let compressed = compressZlib(xmlData)

        // Construct valid DDK mode-1 Body.data: 64-byte header + 4-byte total length + 28-byte pad -> record at offset 32 (file offset 96)
        var bodyData = Data(count: 64)
        let recordOffset: Int64 = 32
        let inner = UInt32(compressed.count + 4)
        let size = inner + 4
        let totalLen = UInt32(32 + 4 + size)
        appendUInt32LE(totalLen, to: &bodyData)
        bodyData.append(Data(count: 28))
        appendUInt32LE(size, to: &bodyData)
        appendUInt32LE(inner, to: &bodyData)
        appendUInt32LE(UInt32(xmlData.count), to: &bodyData)
        bodyData.append(compressed)

        let bodyURL = resources.appendingPathComponent("Body.data")
        try bodyData.write(to: bodyURL)

        // Direct BodyDataReader check
        let decoded = try BodyDataReader.readEntryXML(from: bodyURL, bodyOffset: recordOffset, expectedRecordSize: Int(size + 4))
        XCTAssertEqual(decoded, xml)

        // Create matching search.sqlite
        let dbURL = resources.appendingPathComponent("search.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        let schema = """
            CREATE TABLE entries (id TEXT PRIMARY KEY, headword TEXT, fold TEXT, lang_code TEXT, lang_name TEXT, is_shared INTEGER, body_offset INTEGER, body_size INTEGER) WITHOUT ROWID;
            CREATE TABLE forms (fold TEXT, form TEXT, entry_id TEXT);
            INSERT INTO entries VALUES ('e08dd51e3bac5', 'līmes', 'limes', 'la', 'Latin', 0, 32, \(size + 4));
            INSERT INTO forms VALUES ('limitis', 'līmitis', 'e08dd51e3bac5');
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        let receipt = InstalledPackReceipt(
            packId: "la", bundleId: "app.wordorigins.dict.la", bundleName: bundle.lastPathComponent,
            edition: "2026-12", sourceModified: "2026-12-01T00:00:00Z", sourceSha256: "abc",
            builtAt: "2026-12-01T00:00:00Z", headwordCount: 1, includedLanguages: ["Latin"]
        )
        let installed = InstalledPackInfo(receipt: receipt, bundleURL: bundle, diskBytes: 1024)

        // Diacritic-insensitive search ("limes" matches "līmes")
        let hits = SearchIndexReader.search(query: "lim", in: [installed])
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].headword, "līmes")

        // Inflected form search ("limitis" matches "līmes")
        let formHits = SearchIndexReader.search(query: "limitis", in: [installed])
        XCTAssertEqual(formHits.count, 1)
        XCTAssertEqual(formHits[0].matchedForm, "līmitis")

        // Reference lookup + HTML stripping
        let ref = SearchIndexReader.lookupReference(entryId: "e08dd51e3bac5", bundleId: "app.wordorigins.dict.la", in: [installed])
        XCTAssertNotNil(ref)
        let rendered = try SearchIndexReader.loadRenderedEntry(for: ref!)
        XCTAssertFalse(rendered.innerHTML.contains("<d:entry"))
        XCTAssertFalse(rendered.innerHTML.contains("<d:index"))
        XCTAssertTrue(rendered.innerHTML.contains("boundary, path"))
    }

    func testReadsExistingInstalledWordOriginsBodyDataIfPresent() throws {
        let existingBody = BookmarkStore.expectedDictionariesURL()
            .appendingPathComponent("Word Origins.dictionary/Contents/Resources/Body.data")
        guard FileManager.default.fileExists(atPath: existingBody.path) else {
            throw XCTSkip("No pre-existing Word Origins.dictionary installed on this machine")
        }
        // First record in DDK mode-1 always begins at offset 32 (file offset 96)
        let xml = try BodyDataReader.readEntryXML(from: existingBody, bodyOffset: 32)
        XCTAssertTrue(xml.contains("<d:entry"))
        XCTAssertTrue(xml.contains("language-entry"))
    }

    func testBundledCatalogHasRealWordCountsAndNoDemoData() throws {
        let bundledURL = URL(fileURLWithPath: "/Users/michael/WordOrigins/macOS/WordOriginsApp/Resources/bundled-catalog.json")
        guard FileManager.default.fileExists(atPath: bundledURL.path) else {
            throw XCTSkip("bundled-catalog.json not found at repo path")
        }
        let catalog = try JSONDecoder().decode(CatalogManifest.self, from: Data(contentsOf: bundledURL))
        XCTAssertFalse(catalog.isDemoEdition)
        XCTAssertGreaterThanOrEqual(catalog.packs.count, 18)

        let en = try XCTUnwrap(catalog.pack(id: "en"))
        let ja = try XCTUnwrap(catalog.pack(id: "ja"))
        XCTAssertGreaterThan(en.headwordCount, 100_000)
        XCTAssertGreaterThan(ja.headwordCount, 50_000)
        XCTAssertGreaterThan(en.downloadBytes, 50_000_000)

        let recs = RecommendationEngine.recommendedPacks(for: ["en", "ja"], catalog: catalog)
        XCTAssertFalse(recs.isEmpty)
        for rec in recs {
            XCTAssertFalse(rec.primaryReason.contains("linked origins"))
        }
    }
}
