import XCTest
@testable import WordOriginsCore

final class PackInstallerAndArchiveTests: XCTestCase {
    private func createFakeBundle(
        at parent: URL,
        packId: String,
        bundleName: String,
        bundleId: String,
        edition: String,
        bodyContent: String
    ) throws -> URL {
        let bundle = parent.appendingPathComponent(bundleName, isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleId,
            "CFBundleName": "Word Origins — Test",
            "CFBundleShortVersionString": edition,
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))

        for name in PackInstaller.requiredResources where name != "edition.json" {
            try Data(bodyContent.utf8).write(to: resources.appendingPathComponent(name))
        }

        let receipt = InstalledPackReceipt(
            packId: packId,
            bundleId: bundleId,
            bundleName: bundleName,
            edition: edition,
            sourceModified: "2026-12-01T00:00:00Z",
            sourceSha256: "abc123",
            builtAt: "2026-12-01T01:00:00Z",
            headwordCount: 42,
            includedLanguages: ["Japanese", "Old Japanese"]
        )
        try JSONEncoder().encode(receipt).write(to: resources.appendingPathComponent("edition.json"))
        return bundle
    }

    func testArchiveInstallAtomicSwapAndChecksumRejection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wo-inst-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let srcV1 = root.appendingPathComponent("src-v1", isDirectory: true)
        let srcV2 = root.appendingPathComponent("src-v2", isDirectory: true)
        let dictsDir = root.appendingPathComponent("Dictionaries", isDirectory: true)
        let stagingDir = root.appendingPathComponent("staging", isDirectory: true)
        try FileManager.default.createDirectory(at: dictsDir, withIntermediateDirectories: true)

        let bundleName = "Word Origins — Japanese.dictionary"
        let bundleId = "app.wordorigins.dict.ja"
        let b1 = try createFakeBundle(at: srcV1, packId: "ja", bundleName: bundleName, bundleId: bundleId, edition: "2026-11", bodyContent: "v1-data")
        let b2 = try createFakeBundle(at: srcV2, packId: "ja", bundleName: bundleName, bundleId: bundleId, edition: "2026-12", bodyContent: "v2-updated-data")

        let aar1 = root.appendingPathComponent("ja-v1.aar")
        let aar2 = root.appendingPathComponent("ja-v2.aar")
        try ArchiveExtractor.createAppleArchive(fromDirectory: b1, to: aar1)
        try ArchiveExtractor.createAppleArchive(fromDirectory: b2, to: aar2)

        let sha1 = try ArchiveExtractor.sha256Hex(of: aar1)
        let sha2 = try ArchiveExtractor.sha256Hex(of: aar2)

        func makePack(edition: String, sha: String) -> LanguagePack {
            LanguagePack(
                id: "ja", name: "Japanese", nativeName: "日本語", subtitle: "", category: .modern,
                starterRank: 3, localePrefixes: ["ja"], bundleId: bundleId, bundleName: bundleName,
                edition: edition, sourceModified: "2026-12-01T00:00:00Z", headwordCount: 42,
                includedLanguages: ["Japanese"], downloadUrl: aar1.absoluteString,
                archiveSha256: sha, downloadBytes: 100, installedBytes: 200,
                sampleWords: [], sampleEntry: nil, companions: []
            )
        }

        let installer = PackInstaller(stagingRoot: stagingDir)

        // Mismatched checksum must be rejected
        XCTAssertThrowsError(
            try installer.installArchive(at: aar1, for: makePack(edition: "2026-11", sha: String(repeating: "0", count: 64)), into: dictsDir)
        )

        // First install succeeds
        let installed1 = try installer.installArchive(at: aar1, for: makePack(edition: "2026-11", sha: sha1), into: dictsDir)
        XCTAssertEqual(installed1.receipt.edition, "2026-11")
        XCTAssertEqual(installer.scanInstalledPacks(in: dictsDir)["ja"]?.receipt.edition, "2026-11")

        // Atomic in-place update succeeds at the same bundle path
        let installed2 = try installer.installArchive(at: aar2, for: makePack(edition: "2026-12", sha: sha2), into: dictsDir)
        XCTAssertEqual(installed2.bundleURL, installed1.bundleURL)
        XCTAssertEqual(installed2.receipt.edition, "2026-12")
        let bodyAfter = try String(contentsOf: installed2.bundleURL.appendingPathComponent("Contents/Resources/Body.data"), encoding: .utf8)
        XCTAssertEqual(bodyAfter, "v2-updated-data")

        // Removal cleans up bundle
        try installer.removePack(installed2)
        XCTAssertTrue(installer.scanInstalledPacks(in: dictsDir).isEmpty)
    }
}
