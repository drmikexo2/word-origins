import Foundation

public enum PackInstallerError: LocalizedError, Sendable {
    case missingBundleInArchive(String)
    case invalidBundleIdentifier(expected: String, actual: String?)
    case missingResource(String)
    case receiptMissing(URL)

    public var errorDescription: String? {
        switch self {
        case .missingBundleInArchive(let expected):
            return "Downloaded archive did not contain \(expected)."
        case .invalidBundleIdentifier(let expected, let actual):
            return "Bundle identifier mismatch (expected \(expected), found \(actual ?? "none"))."
        case .missingResource(let name):
            return "Dictionary bundle is missing required resource: \(name)."
        case .receiptMissing(let url):
            return "Missing edition.json inside \(url.lastPathComponent)."
        }
    }
}

/// Validates, atomically installs, scans, and removes Word Origins `.dictionary` packs
/// inside the user's `~/Library/Dictionaries` folder.
public final class PackInstaller: @unchecked Sendable {
    private let stagingRoot: URL
    private let fileManager = FileManager.default
    private let decoder = JSONDecoder()

    public init(stagingRoot: URL) {
        self.stagingRoot = stagingRoot
    }

    public static let requiredResources = [
        "Body.data",
        "KeyText.index",
        "KeyText.data",
        "EntryID.index",
        "EntryID.data",
        "DefaultStyle.css",
        "search.sqlite",
        "edition.json",
    ]

    /// Validates bundle Info.plist, required non-empty resources, and decodes its `edition.json` receipt.
    public func validateBundle(at bundleURL: URL, expectedBundleId: String? = nil) throws -> InstalledPackReceipt {
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        let plistData = try Data(contentsOf: plistURL)
        guard let plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw PackInstallerError.missingResource("Contents/Info.plist")
        }
        let actualId = plist["CFBundleIdentifier"] as? String
        if let expectedBundleId, actualId != expectedBundleId {
            throw PackInstallerError.invalidBundleIdentifier(expected: expectedBundleId, actual: actualId)
        }

        let resources = bundleURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        for name in Self.requiredResources {
            let fileURL = resources.appendingPathComponent(name)
            let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if size <= 0 {
                throw PackInstallerError.missingResource(name)
            }
        }

        let receiptURL = resources.appendingPathComponent("edition.json")
        guard let receiptData = try? Data(contentsOf: receiptURL) else {
            throw PackInstallerError.receiptMissing(bundleURL)
        }
        return try decoder.decode(InstalledPackReceipt.self, from: receiptData)
    }

    /// Verifies SHA-256, extracts `.aar` in-process, validates bundle integrity, and atomically installs
    /// (or swaps in-place) into `dictionariesDirectory`.
    @discardableResult
    public func installArchive(
        at archiveURL: URL,
        for pack: LanguagePack,
        into dictionariesDirectory: URL
    ) throws -> InstalledPackInfo {
        try ArchiveExtractor.verifySHA256(of: archiveURL, expectedHex: pack.archiveSha256)

        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let extractWork = stagingRoot.appendingPathComponent("extract-\(pack.id)-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: extractWork, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: extractWork) }

        try ArchiveExtractor.extractAppleArchive(at: archiveURL, to: extractWork)

        let extractedBundle = try locateDictionaryBundle(in: extractWork, expectedName: pack.bundleName)
        let receipt = try validateBundle(at: extractedBundle, expectedBundleId: pack.bundleId)

        // Stage inside the target Dictionaries directory so replaceItemAt stays on the same APFS volume.
        let volumeStage = dictionariesDirectory.appendingPathComponent(".wo-stage-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: volumeStage, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: volumeStage) }

        let stagedBundle = volumeStage.appendingPathComponent(pack.bundleName, isDirectory: true)
        try fileManager.copyItem(at: extractedBundle, to: stagedBundle)

        let destination = dictionariesDirectory.appendingPathComponent(pack.bundleName, isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: stagedBundle)
        } else {
            try fileManager.moveItem(at: stagedBundle, to: destination)
        }

        let bytes = Self.directorySize(at: destination)
        return InstalledPackInfo(receipt: receipt, bundleURL: destination, diskBytes: bytes)
    }

    /// Scans `dictionariesDirectory` for installed Word Origins packs (identified by `Contents/Resources/edition.json`).
    public func scanInstalledPacks(in dictionariesDirectory: URL) -> [String: InstalledPackInfo] {
        guard let items = try? fileManager.contentsOfDirectory(
            at: dictionariesDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return [:]
        }

        var result: [String: InstalledPackInfo] = [:]
        for item in items where item.pathExtension == "dictionary" {
            let receiptURL = item.appendingPathComponent("Contents/Resources/edition.json")
            guard let data = try? Data(contentsOf: receiptURL),
                  let receipt = try? decoder.decode(InstalledPackReceipt.self, from: data) else {
                continue
            }
            let bytes = Self.directorySize(at: item)
            result[receipt.packId] = InstalledPackInfo(receipt: receipt, bundleURL: item, diskBytes: bytes)
        }
        return result
    }

    public func removePack(_ info: InstalledPackInfo) throws {
        if fileManager.fileExists(atPath: info.bundleURL.path) {
            try fileManager.removeItem(at: info.bundleURL)
        }
    }

    private func locateDictionaryBundle(in directory: URL, expectedName: String) throws -> URL {
        let direct = directory.appendingPathComponent(expectedName, isDirectory: true)
        if fileManager.fileExists(atPath: direct.path) {
            return direct
        }
        let contents = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        if let match = contents.first(where: { $0.pathExtension == "dictionary" }) {
            return match
        }
        throw PackInstallerError.missingBundleInArchive(expectedName)
    }

    public static func directorySize(at url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: []
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
