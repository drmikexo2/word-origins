import Darwin
import Foundation

public enum BookmarkError: LocalizedError, Sendable {
    case notConfigured
    case accessDenied(URL)
    case unexpectedFolder(URL)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Choose your Dictionaries folder (~/Library/Dictionaries) first."
        case .accessDenied(let url):
            return "macOS denied access to \(url.path). Please reconnect your Dictionaries folder."
        case .unexpectedFolder(let url):
            return "Expected ~/Library/Dictionaries, but \(url.lastPathComponent) was selected."
        }
    }
}

/// Manages the user-granted security-scoped bookmark for `~/Library/Dictionaries`
/// in a sandboxed Mac App Store app.
public final class BookmarkStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let bookmarkKey: String
    private let requireDictionariesName: Bool

    public init(
        defaults: UserDefaults = .standard,
        bookmarkKey: String = "WordOrigins.DictionariesFolderBookmark",
        requireDictionariesName: Bool = true
    ) {
        self.defaults = defaults
        self.bookmarkKey = bookmarkKey
        self.requireDictionariesName = requireDictionariesName
    }

    /// Returns the user's real (non-sandbox-container) home directory path via POSIX `getpwuid`,
    /// used strictly to pre-target `NSOpenPanel.directoryURL`.
    public static func realUserHomeURL() -> URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// Ideal initial folder for `NSOpenPanel`: `~/Library/Dictionaries` if present, else `~/Library`.
    public static func suggestedPanelDirectoryURL() -> URL {
        let home = realUserHomeURL()
        let library = home.appendingPathComponent("Library", isDirectory: true)
        let dictionaries = library.appendingPathComponent("Dictionaries", isDirectory: true)
        if FileManager.default.fileExists(atPath: dictionaries.path) {
            return dictionaries
        }
        return library
    }

    public static func expectedDictionariesURL() -> URL {
        realUserHomeURL()
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Dictionaries", isDirectory: true)
    }

    public var hasBookmark: Bool {
        defaults.data(forKey: bookmarkKey) != nil
    }

    public func clearBookmark() {
        defaults.removeObject(forKey: bookmarkKey)
    }

    /// Saves a security-scoped bookmark for the user-selected Dictionaries directory.
    /// If the user picked `~/Library`, creates/uses `Dictionaries` only if granted on `~/Library/Dictionaries`.
    public func saveBookmark(for url: URL) throws {
        let standardized = url.standardizedFileURL
        if requireDictionariesName {
            let comps = standardized.pathComponents
            let isDictionaries = standardized.lastPathComponent == "Dictionaries"
                && comps.count >= 2
                && comps[comps.count - 2] == "Library"
            if !isDictionaries {
                throw BookmarkError.unexpectedFolder(standardized)
            }
        }
        let data = try standardized.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(data, forKey: bookmarkKey)
    }

    /// Resolves the saved security-scoped bookmark (refreshing it if stale) without yet starting access.
    public func resolveURL() throws -> URL {
        guard let data = defaults.data(forKey: bookmarkKey) else {
            throw BookmarkError.notConfigured
        }
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        if isStale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let refreshed = try? url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            ) {
                defaults.set(refreshed, forKey: bookmarkKey)
            }
        }
        return url
    }

    /// Executes `body` while holding security-scoped access to the saved Dictionaries directory.
    public func withAccess<T>(_ body: (URL) throws -> T) throws -> T {
        let url = try resolveURL()
        let started = url.startAccessingSecurityScopedResource()
        defer {
            if started {
                url.stopAccessingSecurityScopedResource()
            }
        }
        // Outside sandbox (e.g. unit tests) startAccessingSecurityScopedResource may return false for temp dirs;
        // verify the directory is actually readable/accessible.
        guard started || FileManager.default.isWritableFile(atPath: url.path) else {
            throw BookmarkError.accessDenied(url)
        }
        return try body(url)
    }
}
