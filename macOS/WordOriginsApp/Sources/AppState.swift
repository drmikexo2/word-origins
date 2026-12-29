import Foundation
import Observation
import SwiftUI
import WordOriginsCore

enum SidebarSection: String, Hashable, CaseIterable, Identifiable {
    case languages
    case explore
    case setup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .languages: return "Languages"
        case .explore: return "Explore"
        case .setup: return "Setup & Guide"
        }
    }

    var systemImage: String {
        switch self {
        case .languages: return "globe"
        case .explore: return "book.pages"
        case .setup: return "checkmark.seal"
        }
    }
}

struct MissingPackPrompt: Equatable, Identifiable {
    let id = UUID()
    let pack: LanguagePack
    let entryId: String
    let displayTerm: String
    let wiktionaryURL: URL?
}

@Observable
@MainActor
final class AppState {
    static let defaultCatalogURL = "https://github.com/drmikexo2/word-origins/releases/download/latest/catalog.json"

    // Navigation
    var selectedSection: SidebarSection = .languages
    var inspectedPackId: String?
    var isInspectorPresented: Bool = false
    var showOnboarding: Bool = false

    // Catalog & Install State
    var catalog: CatalogManifest
    var installedPacks: [String: InstalledPackInfo] = [:]
    var packActivities: [String: PackActivity] = [:]
    var isRefreshingCatalog: Bool = false
    var lastCatalogError: String?
    var lastCheckDate: Date?

    // Permissions & Banners
    var hasDictionariesAccess: Bool = false
    var dictionariesFolderPath: String = BookmarkStore.expectedDictionariesURL().path
    var permissionError: String?
    var newlyInstalledPackIDs: Set<String> = []
    var recentUpdateNotice: String?

    // Settings (backed by UserDefaults)
    var autoCheckUpdates: Bool {
        didSet { defaults.set(autoCheckUpdates, forKey: Keys.autoCheckUpdates) }
    }
    var autoDownloadUpdates: Bool {
        didSet { defaults.set(autoDownloadUpdates, forKey: Keys.autoDownloadUpdates) }
    }
    var catalogURLString: String {
        didSet { defaults.set(catalogURLString, forKey: Keys.catalogURL) }
    }
    var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.completedOnboarding) }
    }

    // Explore State
    var exploreQuery: String = ""
    var exploreFilterPackId: String? = nil
    var exploreResults: [SearchHit] = []
    var currentRenderedEntry: RenderedEntry?
    var exploreHistory: [SearchHit] = []
    var exploreHistoryIndex: Int = -1
    var missingPackPrompt: MissingPackPrompt?

    // Services
    private let defaults = UserDefaults.standard
    private let bookmarkStore: BookmarkStore
    private let catalogClient: CatalogClient
    private let downloader: PackDownloader
    private let installer: PackInstaller
    private let scheduler: UpdateScheduler
    private var downloadTasks: [String: Task<Void, Never>] = [:]
    let bundledCSS: String

    private enum Keys {
        static let autoCheckUpdates = "WordOrigins.AutoCheckUpdates"
        static let autoDownloadUpdates = "WordOrigins.AutoDownloadUpdates"
        static let catalogURL = "WordOrigins.CatalogURL"
        static let completedOnboarding = "WordOrigins.CompletedOnboarding"
    }

    init() {
        let cachesBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let appCache = cachesBase.appendingPathComponent("WordOrigins", isDirectory: true)

        self.bookmarkStore = BookmarkStore(defaults: defaults)
        self.catalogClient = CatalogClient(cacheDirectory: appCache.appendingPathComponent("catalog", isDirectory: true))
        self.downloader = PackDownloader(downloadsDirectory: appCache.appendingPathComponent("downloads", isDirectory: true))
        self.installer = PackInstaller(stagingRoot: appCache.appendingPathComponent("staging", isDirectory: true))
        self.scheduler = UpdateScheduler(defaults: defaults)

        if defaults.object(forKey: Keys.autoCheckUpdates) == nil {
            defaults.set(true, forKey: Keys.autoCheckUpdates)
        }
        if defaults.object(forKey: Keys.autoDownloadUpdates) == nil {
            defaults.set(true, forKey: Keys.autoDownloadUpdates)
        }

        self.autoCheckUpdates = defaults.bool(forKey: Keys.autoCheckUpdates)
        self.autoDownloadUpdates = defaults.bool(forKey: Keys.autoDownloadUpdates)
        let savedCatalogURL = defaults.string(forKey: Keys.catalogURL)
        if let savedCatalogURL,
           !savedCatalogURL.contains("word-origins/word-origins"),
           !savedCatalogURL.contains("127.0.0.1") {
            self.catalogURLString = savedCatalogURL
        } else {
            self.catalogURLString = Self.defaultCatalogURL
            defaults.set(Self.defaultCatalogURL, forKey: Keys.catalogURL)
        }
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.completedOnboarding)
        self.lastCheckDate = scheduler.lastCheckDate

        self.bundledCSS = Self.loadBundledCSS()
        let bundled = Self.loadBundledCatalog()
        if let cached = catalogClient.loadCachedCatalog(),
           !cached.isDemoEdition,
           cached.generatedAt >= bundled.generatedAt {
            self.catalog = cached
        } else {
            self.catalog = bundled
        }

        refreshBookmarkAndScanInstalled()
        if !hasCompletedOnboarding && installedPacks.isEmpty {
            showOnboarding = true
        }

        startBackgroundUpdates()
    }

    // MARK: - Computed Helpers

    var activePackIDs: Set<String> {
        var ids = Set(installedPacks.keys)
        for (pid, activity) in packActivities where activity.isBusy {
            ids.insert(pid)
        }
        return ids
    }

    var updatesAvailable: [LanguagePack] {
        CatalogClient.packsWithUpdates(installed: installedPacks, catalog: catalog)
    }

    var installedList: [LanguagePack] {
        catalog.packs.filter { installedPacks[$0.id] != nil }
    }

    var totalInstalledBytes: Int64 {
        installedPacks.values.reduce(0) { $0 + $1.diskBytes }
    }

    var formattedTotalInstalledSize: String {
        ByteCountFormatter.string(fromByteCount: totalInstalledBytes, countStyle: .file)
    }

    var inspectedPack: LanguagePack? {
        guard let inspectedPackId else { return nil }
        return catalog.pack(id: inspectedPackId)
    }

    var starterSuggestions: [LanguagePack] {
        RecommendationEngine.starterPacks(catalog: catalog, limit: 6)
    }

    var dynamicRecommendations: [AggregatedRecommendation] {
        RecommendationEngine.recommendedPacks(for: activePackIDs, catalog: catalog, limit: 6)
    }

    var playgroundSampleWords: [(word: String, language: String)] {
        var pairs: [(String, String)] = []
        let sourcePacks = installedList.isEmpty ? Array(starterSuggestions.prefix(3)) : installedList
        for pack in sourcePacks {
            for word in pack.sampleWords.prefix(2) {
                pairs.append((word, pack.name))
            }
        }
        return pairs
    }

    // MARK: - Folder Permission & Scanning

    func refreshBookmarkAndScanInstalled() {
        hasDictionariesAccess = bookmarkStore.hasBookmark
        guard bookmarkStore.hasBookmark else {
            installedPacks = [:]
            return
        }
        do {
            let scanned: (URL, [String: InstalledPackInfo]) = try bookmarkStore.withAccess { url in
                (url, installer.scanInstalledPacks(in: url))
            }
            dictionariesFolderPath = scanned.0.path
            installedPacks = scanned.1
            permissionError = nil
        } catch {
            hasDictionariesAccess = false
            installedPacks = [:]
            permissionError = error.localizedDescription
        }
    }

    @discardableResult
    func requestDictionariesFolderAccess() async -> Bool {
        guard let pickedURL = await DictionaryAppLauncher.pickDictionariesFolder() else {
            return false
        }
        do {
            try bookmarkStore.saveBookmark(for: pickedURL)
            permissionError = nil
            refreshBookmarkAndScanInstalled()
            return true
        } catch {
            permissionError = error.localizedDescription
            return false
        }
    }

    func revealDictionariesFolder() {
        if let url = try? bookmarkStore.resolveURL() {
            DictionaryAppLauncher.revealFolderInFinder(url)
        } else {
            DictionaryAppLauncher.revealFolderInFinder(BookmarkStore.suggestedPanelDirectoryURL())
        }
    }

    // MARK: - Catalog & Updates

    func startBackgroundUpdates() {
        scheduler.start { [weak self] in
            guard let self else { return }
            await self.performScheduledUpdateCheck()
        }
        if autoCheckUpdates && scheduler.shouldCheckOnLaunch() {
            Task {
                await refreshCatalog(force: false, allowAutoDownload: autoDownloadUpdates)
            }
        }
    }

    private func performScheduledUpdateCheck() async {
        guard autoCheckUpdates else { return }
        await refreshCatalog(force: false, allowAutoDownload: autoDownloadUpdates)
    }

    func refreshCatalog(force: Bool = true, allowAutoDownload: Bool = false) async {
        guard !isRefreshingCatalog else { return }
        guard let url = URL(string: catalogURLString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            lastCatalogError = "Invalid catalog URL."
            return
        }
        isRefreshingCatalog = true
        defer { isRefreshingCatalog = false }

        do {
            let result = try await catalogClient.fetchCatalog(from: url, ignoreCache: force)
            catalog = result.catalog
            lastCatalogError = nil
            let now = Date()
            lastCheckDate = now
            scheduler.lastCheckDate = now

            if allowAutoDownload && hasDictionariesAccess {
                let pending = updatesAvailable
                if !pending.isEmpty {
                    downloadPacks(pending, isAutoUpdate: true)
                }
            }
        } catch {
            // Keep bundled/cached catalog active even when offline
            if force {
                lastCatalogError = error.localizedDescription
            }
        }
    }

    // MARK: - Downloading, Installing & Removing Packs

    func inspectPack(_ packId: String) {
        inspectedPackId = packId
        isInspectorPresented = true
    }

    func downloadPack(_ pack: LanguagePack, isAutoUpdate: Bool = false) {
        downloadPacks([pack], isAutoUpdate: isAutoUpdate)
    }

    func downloadPacks(_ packs: [LanguagePack], isAutoUpdate: Bool = false) {
        Task {
            if !hasDictionariesAccess {
                let granted = await requestDictionariesFolderAccess()
                guard granted else { return }
            }
            for pack in packs {
                startPackInstallTask(pack, isAutoUpdate: isAutoUpdate)
            }
        }
    }

    func updateAllPacks() {
        downloadPacks(updatesAvailable, isAutoUpdate: false)
    }

    private func startPackInstallTask(_ pack: LanguagePack, isAutoUpdate: Bool) {
        if let current = packActivities[pack.id], current.isBusy { return }
        let wasAlreadyInstalled = installedPacks[pack.id] != nil
        packActivities[pack.id] = .queued

        let task = Task { [weak self] in
            guard let self else { return }
            defer { self.downloadTasks.removeValue(forKey: pack.id) }

            do {
                let archiveURL = try await self.downloader.download(pack: pack) { progress in
                    Task { @MainActor in
                        self.packActivities[pack.id] = .downloading(
                            fraction: progress.fractionCompleted,
                            bytesReceived: progress.bytesReceived,
                            totalBytes: progress.totalBytes
                        )
                    }
                }
                defer { try? FileManager.default.removeItem(at: archiveURL) }

                self.packActivities[pack.id] = .verifying
                try Task.checkCancellation()

                self.packActivities[pack.id] = .installing
                let installer = self.installer
                let bookmarkStore = self.bookmarkStore
                let installedInfo: InstalledPackInfo = try await Task.detached(priority: .userInitiated) {
                    try bookmarkStore.withAccess { dictsURL in
                        try installer.installArchive(at: archiveURL, for: pack, into: dictsURL)
                    }
                }.value

                self.installedPacks[pack.id] = installedInfo
                self.packActivities[pack.id] = .idle

                if wasAlreadyInstalled {
                    self.recentUpdateNotice = "Updated \(pack.name) to edition \(pack.edition). Dictionary.app picks it up immediately; open browsers refresh Look Up after restarting."
                } else {
                    self.newlyInstalledPackIDs.insert(pack.id)
                }

                // Refresh Explore search if active
                if !self.exploreQuery.isEmpty {
                    self.performExploreSearch()
                }
            } catch DownloadManagerError.cancelled, is CancellationError {
                self.packActivities[pack.id] = .idle
            } catch {
                self.packActivities[pack.id] = .failed(error.localizedDescription)
            }
        }
        downloadTasks[pack.id] = task
    }

    func cancelDownload(packId: String) {
        downloader.cancel(packId: packId)
        downloadTasks[packId]?.cancel()
        downloadTasks.removeValue(forKey: packId)
        packActivities[packId] = .idle
    }

    func removePack(_ packId: String) {
        guard let info = installedPacks[packId] else { return }
        do {
            try bookmarkStore.withAccess { _ in
                try installer.removePack(info)
            }
            installedPacks.removeValue(forKey: packId)
            newlyInstalledPackIDs.remove(packId)
            if currentRenderedEntry?.hit.packId == packId {
                currentRenderedEntry = nil
            }
            if !exploreQuery.isEmpty {
                performExploreSearch()
            }
        } catch {
            packActivities[packId] = .failed(error.localizedDescription)
        }
    }

    func clearDownloadCache() {
        let cachesBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let downloads = cachesBase.appendingPathComponent("WordOrigins/downloads", isDirectory: true)
        try? FileManager.default.removeItem(at: downloads)
    }

    // MARK: - In-App Explore Reader

    func performExploreSearch() {
        let query = exploreQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            exploreResults = []
            return
        }
        let targetPacks: [InstalledPackInfo]
        if let filterId = exploreFilterPackId, let single = installedPacks[filterId] {
            targetPacks = [single]
        } else {
            targetPacks = Array(installedPacks.values)
        }
        guard !targetPacks.isEmpty else {
            exploreResults = []
            return
        }
        do {
            let hits = try bookmarkStore.withAccess { _ in
                SearchIndexReader.search(query: query, in: targetPacks, limit: 60)
            }
            exploreResults = hits
        } catch {
            exploreResults = []
        }
    }

    func selectExploreHit(_ hit: SearchHit, recordHistory: Bool = true) {
        missingPackPrompt = nil
        do {
            let rendered = try bookmarkStore.withAccess { _ in
                try SearchIndexReader.loadRenderedEntry(for: hit)
            }
            currentRenderedEntry = rendered
            if recordHistory {
                if exploreHistoryIndex >= 0 && exploreHistoryIndex < exploreHistory.count - 1 {
                    exploreHistory.removeSubrange((exploreHistoryIndex + 1)...)
                }
                if exploreHistory.last?.id != hit.id {
                    exploreHistory.append(hit)
                    exploreHistoryIndex = exploreHistory.count - 1
                }
            }
        } catch {
            // Keep previous entry if load fails
        }
    }

    var canGoBackInExplore: Bool { exploreHistoryIndex > 0 }
    var canGoForwardInExplore: Bool { exploreHistoryIndex >= 0 && exploreHistoryIndex < exploreHistory.count - 1 }

    func exploreGoBack() {
        guard canGoBackInExplore else { return }
        exploreHistoryIndex -= 1
        selectExploreHit(exploreHistory[exploreHistoryIndex], recordHistory: false)
    }

    func exploreGoForward() {
        guard canGoForwardInExplore else { return }
        exploreHistoryIndex += 1
        selectExploreHit(exploreHistory[exploreHistoryIndex], recordHistory: false)
    }

    func handleDictionaryLink(entryId: String, bundleId: String, displayTerm: String) {
        let packs = Array(installedPacks.values)
        if let hit = try? bookmarkStore.withAccess({ _ in
            SearchIndexReader.lookupReference(entryId: entryId, bundleId: bundleId, in: packs)
        }) {
            selectExploreHit(hit, recordHistory: true)
            return
        }
        // Target pack is not installed yet -> surface inline recommendation prompt!
        if let pack = catalog.pack(bundleId: bundleId) {
            let cleanTerm = displayTerm.trimmingCharacters(in: .whitespacesAndNewlines)
            let encodedWord = cleanTerm.replacingOccurrences(of: " ", with: "_")
                .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? cleanTerm
            let encodedLang = pack.name.replacingOccurrences(of: " ", with: "_")
                .addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? pack.name
            let wikiURL = URL(string: "https://en.wiktionary.org/wiki/\(encodedWord)#\(encodedLang)")
            missingPackPrompt = MissingPackPrompt(
                pack: pack,
                entryId: entryId,
                displayTerm: cleanTerm.isEmpty ? pack.name : cleanTerm,
                wiktionaryURL: wikiURL
            )
        }
    }

    func searchAndOpenWord(_ word: String) {
        selectedSection = .explore
        exploreQuery = word
        performExploreSearch()
        if let first = exploreResults.first {
            selectExploreHit(first)
        }
    }

    // MARK: - Bundled Resources

    private static func loadBundledCSS() -> String {
        if let url = Bundle.main.url(forResource: "WordOrigins", withExtension: "css"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return """
        :root { color-scheme: light dark; }
        body { font: 12pt ui-serif; color: CanvasText; margin: 1em; line-height: 1.45; }
        .headword { font-size: 158%; font-weight: 500; }
        .language, .pos, .meaning { font-family: system-ui; color: -apple-system-secondary-label; }
        .term { font-style: italic; }
        """
    }

    private static func loadBundledCatalog() -> CatalogManifest {
        if let url = Bundle.main.url(forResource: "bundled-catalog", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let manifest = try? JSONDecoder().decode(CatalogManifest.self, from: data) {
            return manifest
        }
        return CatalogManifest(
            schemaVersion: 1,
            edition: "offline",
            generatedAt: "",
            sourceModified: "",
            attribution: "Adapted from English Wiktionary contributors via Kaikki.org.",
            licenseName: "CC BY-SA 4.0",
            licenseUrl: "https://creativecommons.org/licenses/by-sa/4.0/",
            packs: []
        )
    }
}
