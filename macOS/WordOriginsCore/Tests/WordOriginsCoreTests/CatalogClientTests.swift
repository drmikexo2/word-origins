import XCTest
@testable import WordOriginsCore

final class CatalogClientTests: XCTestCase {
    func testFetchFileCatalogAndDetectUpdates() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wo-cat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let manifest = CatalogManifest(
            schemaVersion: 1,
            edition: "2026-12",
            generatedAt: "2026-12-01T00:00:00Z",
            sourceModified: "2026-12-01T00:00:00Z",
            attribution: "Wiktionary",
            licenseName: "CC BY-SA 4.0",
            licenseUrl: "https://creativecommons.org/licenses/by-sa/4.0/",
            packs: [
                LanguagePack(
                    id: "en", name: "English", nativeName: "English", subtitle: "", category: .modern,
                    starterRank: 1, localePrefixes: ["en"], bundleId: "app.wordorigins.dict.en",
                    bundleName: "Word Origins — English.dictionary", edition: "2026-12",
                    sourceModified: "2026-12-01T00:00:00Z", headwordCount: 100,
                    includedLanguages: ["English"], downloadUrl: "https://example.com/en.aar",
                    archiveSha256: String(repeating: "f", count: 64), downloadBytes: 1000,
                    installedBytes: 2000, sampleWords: ["limit"], sampleEntry: nil, companions: []
                )
            ]
        )

        let feedURL = root.appendingPathComponent("catalog.json")
        try JSONEncoder().encode(manifest).write(to: feedURL)

        let client = CatalogClient(cacheDirectory: root.appendingPathComponent("cache"))
        let fetched = try await client.fetchCatalog(from: feedURL)
        XCTAssertEqual(fetched.catalog.edition, "2026-12")
        XCTAssertEqual(client.loadCachedCatalog()?.packs.count, 1)

        let oldReceipt = InstalledPackReceipt(
            packId: "en", bundleId: "app.wordorigins.dict.en", bundleName: "Word Origins — English.dictionary",
            edition: "2026-11", sourceModified: "2026-11-01T00:00:00Z", sourceSha256: "old",
            builtAt: "2026-11-01T00:00:00Z", headwordCount: 95, includedLanguages: ["English"]
        )
        let installed = ["en": InstalledPackInfo(receipt: oldReceipt, bundleURL: root, diskBytes: 1500)]
        let updates = CatalogClient.packsWithUpdates(installed: installed, catalog: fetched.catalog)
        XCTAssertEqual(updates.map(\.id), ["en"])
    }
}
