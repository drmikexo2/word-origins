import XCTest
@testable import WordOriginsCore

final class RecommendationEngineTests: XCTestCase {
    private func sampleCatalog() -> CatalogManifest {
        func pack(
            _ id: String,
            _ name: String,
            rank: Int,
            locales: [String] = [],
            companions: [CompanionLink] = []
        ) -> LanguagePack {
            LanguagePack(
                id: id,
                name: name,
                nativeName: name,
                subtitle: name,
                category: id == "proto" ? .proto : .modern,
                starterRank: rank,
                localePrefixes: locales,
                bundleId: "app.wordorigins.dict.\(id)",
                bundleName: "Word Origins — \(name).dictionary",
                edition: "2026-12",
                sourceModified: "2026-12-01T00:00:00Z",
                headwordCount: 10_000,
                includedLanguages: [name],
                downloadUrl: "https://example.com/\(id).aar",
                archiveSha256: String(repeating: "a", count: 64),
                downloadBytes: 50_000_000,
                installedBytes: 80_000_000,
                sampleWords: [],
                sampleEntry: nil,
                companions: companions
            )
        }

        return CatalogManifest(
            schemaVersion: 1,
            edition: "2026-12",
            generatedAt: "2026-12-01T00:00:00Z",
            sourceModified: "2026-12-01T00:00:00Z",
            attribution: "Wiktionary",
            licenseName: "CC BY-SA 4.0",
            licenseUrl: "https://creativecommons.org/licenses/by-sa/4.0/",
            packs: [
                pack("en", "English", rank: 1, locales: ["en"], companions: [
                    CompanionLink(packId: "la", linkCount: 35_000, reason: "Classical vocabulary"),
                    CompanionLink(packId: "fr", linkCount: 22_000, reason: "Norman & French loans"),
                    CompanionLink(packId: "proto", linkCount: 18_000, reason: "Proto-Germanic & PIE"),
                ]),
                pack("es", "Spanish", rank: 2, locales: ["es"], companions: [
                    CompanionLink(packId: "la", linkCount: 28_000, reason: "Latin ancestry"),
                    CompanionLink(packId: "ar", linkCount: 3_100, reason: "Arabic loanwords"),
                ]),
                pack("ja", "Japanese", rank: 3, locales: ["ja"], companions: [
                    CompanionLink(packId: "zh", linkCount: 24_180, reason: "Sino-Japanese roots"),
                    CompanionLink(packId: "en", linkCount: 14_320, reason: "Modern loanwords"),
                    CompanionLink(packId: "proto", linkCount: 3_100, reason: "Proto-Japonic roots"),
                    CompanionLink(packId: "nl", linkCount: 680, reason: "Edo-period rangaku"),
                    CompanionLink(packId: "pt", linkCount: 410, reason: "Early trade loanwords"),
                ]),
                pack("zh", "Chinese", rank: 4, locales: ["zh", "cmn"]),
                pack("fr", "French", rank: 5, locales: ["fr"]),
                pack("la", "Latin", rank: 6, locales: ["la"]),
                pack("nl", "Dutch", rank: 7, locales: ["nl"]),
                pack("pt", "Portuguese", rank: 8, locales: ["pt"]),
                pack("ar", "Arabic", rank: 9, locales: ["ar"]),
                pack("proto", "Proto-Languages", rank: 10),
            ]
        )
    }

    func testSelectingJapaneseSuggestsExpectedCompanions() {
        let catalog = sampleCatalog()
        let recs = RecommendationEngine.companions(for: "ja", excluding: ["en"], catalog: catalog, limit: 5)
        XCTAssertEqual(recs.map(\.pack.id), ["zh", "proto", "nl", "pt"])
        XCTAssertEqual(recs[0].reason, "Sino-Japanese roots")
        XCTAssertEqual(recs[0].citationSummary, "Cited in 24,180 Japanese words")
        XCTAssertFalse(recs[0].reason.contains("linked origins"))
    }

    func testFormattedWordCountsAndSingularPlural() {
        let catalog = sampleCatalog()
        XCTAssertEqual(catalog.pack(id: "en")?.formattedWordCount, "10K words")

        func countLabel(_ n: Int) -> String {
            LanguagePack(
                id: "t", name: "Test", nativeName: "Test", subtitle: "", category: .modern,
                starterRank: 1, localePrefixes: [], bundleId: "b", bundleName: "b.dictionary",
                edition: "2026-10", sourceModified: "", headwordCount: n, includedLanguages: [],
                downloadUrl: "", archiveSha256: "", downloadBytes: 1000, installedBytes: 2000,
                sampleWords: [], sampleEntry: nil, companions: []
            ).formattedWordCount
        }
        XCTAssertEqual(countLabel(1), "1 word")
        XCTAssertEqual(countLabel(7_294), "7,294 words")
        XCTAssertEqual(countLabel(58_725), "58.7K words")
        XCTAssertEqual(countLabel(553_129), "553K words")
        XCTAssertEqual(countLabel(1_250_000), "1.2M words")
    }

    func testAggregatedRecommendationsBlendMultipleLanguages() {
        let catalog = sampleCatalog()
        let recs = RecommendationEngine.recommendedPacks(for: ["en", "ja"], catalog: catalog, limit: 5)
        // Proto-Languages is cited strongly by BOTH English and Japanese so it should rank at the top.
        XCTAssertEqual(recs.first?.pack.id, "proto")
        XCTAssertEqual(Set(recs.first?.sourcePackNames ?? []), ["English", "Japanese"])
        XCTAssertTrue(recs.contains(where: { $0.pack.id == "zh" }))
        XCTAssertTrue(recs.contains(where: { $0.pack.id == "la" }))
        XCTAssertFalse(recs.contains(where: { $0.pack.id == "en" || $0.pack.id == "ja" }))
    }

    func testStarterPacksPrioritizeSystemLocale() {
        let catalog = sampleCatalog()
        let starters = RecommendationEngine.starterPacks(preferredLocales: ["ja-JP", "es-MX"], catalog: catalog, limit: 4)
        XCTAssertEqual(starters.prefix(2).map(\.id), ["ja", "es"])
        XCTAssertEqual(starters.count, 4)
    }
}
