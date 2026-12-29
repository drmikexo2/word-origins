import AppKit
import Foundation
import WordOriginsCore

@MainActor
enum DictionaryAppLauncher {
    static let dictionaryAppURL = URL(fileURLWithPath: "/System/Applications/Dictionary.app")

    static func openDictionaryApp() {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: dictionaryAppURL, configuration: config) { _, _ in }
    }

    static func openWordInDictionary(_ word: String) {
        let encoded = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
        if let url = URL(string: "dict://\(encoded)") {
            NSWorkspace.shared.open(url)
        } else {
            openDictionaryApp()
        }
    }

    static func openReferenceInDictionary(entryId: String, bundleId: String) {
        if let url = URL(string: "x-dictionary:r:\(entryId):\(bundleId)") {
            NSWorkspace.shared.open(url)
        } else {
            openDictionaryApp()
        }
    }

    static func revealFolderInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func openExternalURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// Presents a pre-targeted NSOpenPanel so the user can grant one-time write permission
    /// to `~/Library/Dictionaries` inside the Mac App Store sandbox.
    static func pickDictionariesFolder() async -> URL? {
        await withCheckedContinuation { continuation in
            let panel = NSOpenPanel()
            panel.title = "Connect Your Dictionaries Folder"
            panel.message = "Choose your Library/Dictionaries folder so Word Origins can install and update dictionaries for Apple's Dictionary app and Look Up."
            panel.prompt = "Allow Dictionaries Folder"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.showsHiddenFiles = true
            panel.directoryURL = BookmarkStore.suggestedPanelDirectoryURL()

            panel.begin { response in
                guard response == .OK, let url = panel.url else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: url)
            }
        }
    }
}
