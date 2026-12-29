import Foundation

public enum CatalogClientError: LocalizedError, Sendable {
    case invalidURL(String)
    case httpStatus(Int)
    case unsupportedSchema(Int)
    case missingData

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw): return "Invalid catalog URL: \(raw)"
        case .httpStatus(let code): return "Catalog server returned HTTP \(code)."
        case .unsupportedSchema(let version): return "Catalog format v\(version) requires a newer version of Word Origins."
        case .missingData: return "Catalog response was empty."
        }
    }
}

public struct CatalogFetchResult: Sendable {
    public let catalog: CatalogManifest
    public let fromCache: Bool
    public let etag: String?
}

public final class CatalogClient: @unchecked Sendable {
    private let session: URLSession
    private let cacheDirectory: URL
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    public init(session: URLSession = .shared, cacheDirectory: URL) {
        self.session = session
        self.cacheDirectory = cacheDirectory
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    private var cachedCatalogURL: URL { cacheDirectory.appendingPathComponent("catalog-cache.json") }
    private var cachedETagURL: URL { cacheDirectory.appendingPathComponent("catalog.etag") }

    public func loadCachedCatalog() -> CatalogManifest? {
        guard let data = try? Data(contentsOf: cachedCatalogURL),
              let manifest = try? decoder.decode(CatalogManifest.self, from: data),
              manifest.schemaVersion == 1 else {
            return nil
        }
        return manifest
    }

    public func fetchCatalog(from url: URL, ignoreCache: Bool = false) async throws -> CatalogFetchResult {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        if url.isFileURL {
            let data = try Data(contentsOf: url)
            let manifest = try decodeAndValidate(data)
            try? data.write(to: cachedCatalogURL, options: .atomic)
            return CatalogFetchResult(catalog: manifest, fromCache: false, etag: nil)
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if !ignoreCache,
           let etag = try? String(contentsOf: cachedETagURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           !etag.isEmpty,
           loadCachedCatalog() != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CatalogClientError.missingData
        }

        if http.statusCode == 304, let cached = loadCachedCatalog() {
            return CatalogFetchResult(
                catalog: cached,
                fromCache: true,
                etag: http.value(forHTTPHeaderField: "ETag")
            )
        }

        guard (200..<300).contains(http.statusCode) else {
            throw CatalogClientError.httpStatus(http.statusCode)
        }

        let manifest = try decodeAndValidate(data)
        try? data.write(to: cachedCatalogURL, options: .atomic)
        let newETag = http.value(forHTTPHeaderField: "ETag")
        if let newETag, !newETag.isEmpty {
            try? newETag.write(to: cachedETagURL, atomically: true, encoding: .utf8)
        }
        return CatalogFetchResult(catalog: manifest, fromCache: false, etag: newETag)
    }

    private func decodeAndValidate(_ data: Data) throws -> CatalogManifest {
        let manifest = try decoder.decode(CatalogManifest.self, from: data)
        guard manifest.schemaVersion == 1 else {
            throw CatalogClientError.unsupportedSchema(manifest.schemaVersion)
        }
        return manifest
    }

    public static func packsWithUpdates(
        installed: [String: InstalledPackInfo],
        catalog: CatalogManifest
    ) -> [LanguagePack] {
        catalog.packs.filter { pack in
            guard let current = installed[pack.id] else { return false }
            return current.receipt.hasUpdate(comparedTo: pack)
        }
    }
}
