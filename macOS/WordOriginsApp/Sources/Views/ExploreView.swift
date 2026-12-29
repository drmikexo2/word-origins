import SwiftUI
import WordOriginsCore

struct ExploreView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if appState.installedList.isEmpty {
            ContentUnavailableView {
                Label("No Languages Downloaded Yet", systemImage: "book.pages")
            } description: {
                Text("Download at least one language pack to search etymologies offline here and in Apple's Dictionary app.")
            } actions: {
                Button("Browse Languages") {
                    appState.selectedSection = .languages
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            HSplitView {
                searchSidebar
                    .frame(minWidth: 230, idealWidth: 270, maxWidth: 340)

                entryDetailPane
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Explore")
        }
    }

    private var searchSidebar: some View {
        @Bindable var state = appState
        return VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search word origins…", text: $state.exploreQuery)
                        .textFieldStyle(.plain)
                        .onChange(of: appState.exploreQuery) { _, _ in
                            appState.performExploreSearch()
                        }
                    if !appState.exploreQuery.isEmpty {
                        Button {
                            appState.exploreQuery = ""
                            appState.exploreResults = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))

                if appState.installedList.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            FilterPill(title: "All", isSelected: appState.exploreFilterPackId == nil) {
                                appState.exploreFilterPackId = nil
                                appState.performExploreSearch()
                            }
                            ForEach(appState.installedList) { pack in
                                FilterPill(title: pack.name, isSelected: appState.exploreFilterPackId == pack.id) {
                                    appState.exploreFilterPackId = pack.id
                                    appState.performExploreSearch()
                                }
                            }
                        }
                    }
                }
            }
            .padding(12)

            Divider()

            if appState.exploreQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Try Exploring")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    FlowChipWrap(items: appState.playgroundSampleWords.map(\.word)) { word in
                        Button {
                            appState.searchAndOpenWord(word)
                        } label: {
                            Text(word)
                                .font(.system(.callout, design: .serif))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1)))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if appState.exploreResults.isEmpty {
                ContentUnavailableView.search(text: appState.exploreQuery)
            } else {
                List(appState.exploreResults) { hit in
                    let selected = appState.currentRenderedEntry?.hit.id == hit.id
                    Button {
                        appState.selectExploreHit(hit)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(hit.headword)
                                    .font(.system(.body, design: .serif, weight: .medium))
                                Spacer()
                                Text(hit.langName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let form = hit.matchedForm {
                                Text("from form “\(form)”")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 4)
                        .background(
                            selected ? Color.accentColor.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.inset)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var entryDetailPane: some View {
        VStack(spacing: 0) {
            // History & Dictionary.app bar
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Button {
                        appState.exploreGoBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!appState.canGoBackInExplore)
                    .help("Previous entry (⌘[)")

                    Button {
                        appState.exploreGoForward()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!appState.canGoForwardInExplore)
                    .help("Next entry (⌘])")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if let entry = appState.currentRenderedEntry {
                    Text(entry.hit.headword)
                        .font(.system(.headline, design: .serif))
                    Text(entry.hit.langName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let entry = appState.currentRenderedEntry {
                    Button {
                        DictionaryAppLauncher.openReferenceInDictionary(
                            entryId: entry.hit.entryId,
                            bundleId: entry.hit.bundleId
                        )
                    } label: {
                        Label("Open in Dictionary.app", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Inline prompt when clicking a cited word whose pack isn't downloaded yet!
            if let prompt = appState.missingPackPrompt {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("“\(prompt.displayTerm)” is in the \(prompt.pack.name) pack")
                            .font(.subheadline.weight(.medium))
                        Text("Download \(prompt.pack.name) (\(prompt.pack.formattedDownloadSize)) to follow this word origin offline.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Download \(prompt.pack.name)") {
                        appState.downloadPack(prompt.pack)
                        appState.missingPackPrompt = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    if let wiki = prompt.wiktionaryURL {
                        Button("Wiktionary") {
                            DictionaryAppLauncher.openExternalURL(wiki)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button {
                        appState.missingPackPrompt = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.accentColor.opacity(0.08))

                Divider()
            }

            if let entry = appState.currentRenderedEntry {
                DictionaryWebView(
                    bodyHTML: entry.innerHTML,
                    css: appState.bundledCSS,
                    compact: false,
                    onReferenceClick: { entryId, bundleId, term in
                        appState.handleDictionaryLink(entryId: entryId, bundleId: bundleId, displayTerm: term)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Follow a Word's History",
                    systemImage: "text.magnifyingglass",
                    description: Text("Search any headword or click a sample term on the left. Click italicized source words inside entries to trace roots across languages.")
                )
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct FilterPill: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor), in: Capsule())
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

struct FlowChipWrap<Content: View>: View {
    let items: [String]
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                content(item)
            }
        }
    }
}
