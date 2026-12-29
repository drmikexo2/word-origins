import SwiftUI
import WordOriginsCore

struct ContentView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState

        NavigationSplitView {
            SidebarView()
        } detail: {
            Group {
                switch appState.selectedSection {
                case .languages:
                    LanguagesView()
                case .explore:
                    ExploreView()
                case .setup:
                    SetupGuideView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .inspector(isPresented: $state.isInspectorPresented) {
            if let pack = appState.inspectedPack {
                LanguageInspectorView(pack: pack)
                    .inspectorColumnWidth(min: 300, ideal: 340, max: 420)
            } else {
                ContentUnavailableView(
                    "Select a Language",
                    systemImage: "globe",
                    description: Text("Click any language pack to preview an origin entry and see its companion languages.")
                )
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    DictionaryAppLauncher.openDictionaryApp()
                } label: {
                    Label("Open Dictionary", systemImage: "book.closed")
                }
                .help("Open Apple's Dictionary app")

                Button {
                    Task { await appState.refreshCatalog(force: true) }
                } label: {
                    if appState.isRefreshingCatalog {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Check for Updates", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(appState.isRefreshingCatalog)
                .help("Check for new monthly Wiktionary editions")

                if appState.selectedSection == .languages {
                    Button {
                        appState.isInspectorPresented.toggle()
                    } label: {
                        Label("Toggle Inspector", systemImage: "sidebar.right")
                    }
                    .help("Show or hide language details & companion suggestions")
                }
            }
        }
        .sheet(isPresented: $state.showOnboarding) {
            OnboardingSheet()
                .environment(appState)
                .frame(width: 680, height: 560)
        }
    }
}
