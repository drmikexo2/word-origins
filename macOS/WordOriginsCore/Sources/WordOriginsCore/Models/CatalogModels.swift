import Foundation

public enum PackCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case modern
    case classical
    case regional
    case proto

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .modern: return "Modern"
        case .classical: return "Classical"
        case .regional: return "Regional & Americas"
        case .proto: return "Proto-Languages"
        }
    }
}

public struct CompanionLink: Codable, Hashable, Sendable {
    public let packId: String
    public let linkCount: Int
    public let reason: String?

    public init(packId: String, linkCount: Int, reason: String? = nil) {
        self.packId = packId
        self.linkCount = linkCount
        self.reason = reason
    }
}

public struct SampleEntry: Codable, Hashable, Sendable {
    public let word: String
    public let language: String
    public let html: String

    public init(word: String, language: String, html: String) {
        self.word = word
        self.language = language
        self.html = html
    }
}

public struct LanguagePack: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let nativeName: String
    public let subtitle: String
    public let category: PackCategory
    public let starterRank: Int
    public let localePrefixes: [String]
    public let bundleId: String
    public let bundleName: String
    public let edition: String
    public let sourceModified: String
    public let headwordCount: Int
    public let includedLanguages: [String]
    public let downloadUrl: String
    public let archiveSha256: String
    public let downloadBytes: Int64
    public let installedBytes: Int64
    public let sampleWords: [String]
    public let sampleEntry: SampleEntry?
    public let companions: [CompanionLink]

    public init(
        id: String,
        name: String,
        nativeName: String,
        subtitle: String,
        category: PackCategory,
        starterRank: Int,
        localePrefixes: [String],
        bundleId: String,
        bundleName: String,
        edition: String,
        sourceModified: String,
        headwordCount: Int,
        includedLanguages: [String],
        downloadUrl: String,
        archiveSha256: String,
        downloadBytes: Int64,
        installedBytes: Int64,
        sampleWords: [String],
        sampleEntry: SampleEntry?,
        companions: [CompanionLink]
    ) {
        self.id = id
        self.name = name
        self.nativeName = nativeName
        self.subtitle = subtitle
        self.category = category
        self.starterRank = starterRank
        self.localePrefixes = localePrefixes
        self.bundleId = bundleId
        self.bundleName = bundleName
        self.edition = edition
        self.sourceModified = sourceModified
        self.headwordCount = headwordCount
        self.includedLanguages = includedLanguages
        self.downloadUrl = downloadUrl
        self.archiveSha256 = archiveSha256
        self.downloadBytes = downloadBytes
        self.installedBytes = installedBytes
        self.sampleWords = sampleWords
        self.sampleEntry = sampleEntry
        self.companions = companions
    }

    public var formattedWordCount: String {
        if headwordCount >= 1_000_000 {
            return String(format: "%.1fM words", Double(headwordCount) / 1_000_000)
                .replacingOccurrences(of: ".0M", with: "M")
        } else if headwordCount >= 100_000 {
            return "\(Int((Double(headwordCount) / 1_000).rounded()))K words"
        } else if headwordCount >= 10_000 {
            return String(format: "%.1fK words", Double(headwordCount) / 1_000)
                .replacingOccurrences(of: ".0K", with: "K")
        } else if headwordCount == 1 {
            return "1 word"
        } else {
            return "\(headwordCount.formatted()) words"
        }
    }

    public var formattedDownloadSize: String {
        ByteCountFormatter.string(fromByteCount: downloadBytes, countStyle: .file)
    }

    public var formattedInstalledSize: String {
        ByteCountFormatter.string(fromByteCount: installedBytes, countStyle: .file)
    }
}

public struct CatalogManifest: Codable, Hashable, Sendable {
    public let schemaVersion: Int
    public let edition: String
    public let generatedAt: String
    public let sourceModified: String
    public let attribution: String
    public let licenseName: String
    public let licenseUrl: String
    public let packs: [LanguagePack]

    public var isDemoEdition: Bool {
        edition.hasSuffix("-demo")
    }

    public init(
        schemaVersion: Int,
        edition: String,
        generatedAt: String,
        sourceModified: String,
        attribution: String,
        licenseName: String,
        licenseUrl: String,
        packs: [LanguagePack]
    ) {
        self.schemaVersion = schemaVersion
        self.edition = edition
        self.generatedAt = generatedAt
        self.sourceModified = sourceModified
        self.attribution = attribution
        self.licenseName = licenseName
        self.licenseUrl = licenseUrl
        self.packs = packs
    }

    public func pack(id: String) -> LanguagePack? {
        packs.first { $0.id == id }
    }

    public func pack(bundleId: String) -> LanguagePack? {
        packs.first { $0.bundleId == bundleId }
    }
}

public struct InstalledPackReceipt: Codable, Hashable, Sendable {
    public let packId: String
    public let bundleId: String
    public let bundleName: String
    public let edition: String
    public let sourceModified: String
    public let sourceSha256: String
    public let builtAt: String
    public let headwordCount: Int
    public let includedLanguages: [String]

    public init(
        packId: String,
        bundleId: String,
        bundleName: String,
        edition: String,
        sourceModified: String,
        sourceSha256: String,
        builtAt: String,
        headwordCount: Int,
        includedLanguages: [String]
    ) {
        self.packId = packId
        self.bundleId = bundleId
        self.bundleName = bundleName
        self.edition = edition
        self.sourceModified = sourceModified
        self.sourceSha256 = sourceSha256
        self.builtAt = builtAt
        self.headwordCount = headwordCount
        self.includedLanguages = includedLanguages
    }

    public func hasUpdate(comparedTo remote: LanguagePack) -> Bool {
        edition != remote.edition || sourceModified != remote.sourceModified
    }
}

public struct InstalledPackInfo: Hashable, Identifiable, Sendable {
    public var id: String { receipt.packId }
    public let receipt: InstalledPackReceipt
    public let bundleURL: URL
    public let diskBytes: Int64

    public init(receipt: InstalledPackReceipt, bundleURL: URL, diskBytes: Int64) {
        self.receipt = receipt
        self.bundleURL = bundleURL
        self.diskBytes = diskBytes
    }
}

public enum PackActivity: Equatable, Sendable {
    case idle
    case queued
    case downloading(fraction: Double, bytesReceived: Int64, totalBytes: Int64)
    case verifying
    case installing
    case failed(String)

    public var isBusy: Bool {
        switch self {
        case .queued, .downloading, .verifying, .installing: return true
        case .idle, .failed: return false
        }
    }
}
