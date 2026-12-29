import SwiftUI

@main
struct WordOriginsApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup("Word Origins") {
            ContentView()
                .environment(appState)
                .frame(minWidth: 920, minHeight: 620)
        }
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Dictionary Updates…") {
                    Task { await appState.refreshCatalog(force: true) }
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])
            }
            CommandMenu("Dictionary") {
                Button("Open Apple Dictionary") {
                    DictionaryAppLauncher.openDictionaryApp()
                }
                .keyboardShortcut("d", modifiers: [.command, .option])

                Button("Reveal Dictionaries Folder") {
                    appState.revealDictionariesFolder()
                }

                Divider()

                Button("Show Setup Walkthrough") {
                    appState.showOnboarding = true
                }
            }
            CommandMenu("Explore") {
                Button("Back") {
                    appState.exploreGoBack()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!appState.canGoBackInExplore)

                Button("Forward") {
                    appState.exploreGoForward()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!appState.canGoForwardInExplore)
            }
        }

        Settings {
            SettingsView()
                .environment(appState)
                .frame(width: 560, height: 420)
        }
    }
}
