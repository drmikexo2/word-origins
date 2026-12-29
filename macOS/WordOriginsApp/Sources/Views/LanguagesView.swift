import SwiftUI
import WordOriginsCore

struct LanguagesView: View {
    @Environment(AppState.self) private var appState
    @State private var searchText: String = ""
    @State private var selectedCategory: PackCategory? = nil

    private var filteredCatalog: [LanguagePack] {
        appState.catalog.packs.filter { pack in
            if let selectedCategory, pack.category != selectedCategory {
                return false
            }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !q.isEmpty else { return true }
            return pack.name.lowercased().contains(q)
                || pack.nativeName.lowercased().contains(q)
                || pack.subtitle.lowercased().contains(q)
                || pack.includedLanguages.contains(where: { $0.lowercased().contains(q) })
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                headerSection
                bannersSection

                if !appState.installedList.isEmpty {
                    installedSection
                }

                recommendationsSection
                allLanguagesSection
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Languages")
    }

    private var headerSection: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Word Origins Languages")
                        .font(.system(.title, design: .serif, weight: .semibold))
                    if appState.catalog.isDemoEdition {
                        Text("Demo Catalog")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.16), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                Text("Offline etymologies for Apple's Dictionary app, Look Up, and in-app exploration.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !appState.updatesAvailable.isEmpty {
                Button {
                    appState.updateAllPacks()
                } label: {
                    Label("Update All (\(appState.updatesAvailable.count))", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private var bannersSection: some View {
        if !appState.hasDictionariesAccess {
            BannerCard(
                icon: "folder.badge.plus",
                tint: .orange,
                title: "Connect Your Dictionaries Folder",
                message: "Grant one-time permission to ~/Library/Dictionaries so Word Origins can install and auto-update language packs for Apple's Dictionary app."
            ) {
                Button("Connect Folder…") {
                    Task { await appState.requestDictionariesFolderAccess() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        } else if !appState.newlyInstalledPackIDs.isEmpty {
            let count = appState.newlyInstalledPackIDs.count
            let noun = count == 1 ? "language pack" : "\(count) language packs"
            BannerCard(
                icon: "book.closed.fill",
                tint: .accentColor,
                title: "Ready to Enable in Apple Dictionary",
                message: "You installed \(noun). Open Dictionary → Settings (⌘,) and check the Word Origins boxes to use them with Force Click and Look Up."
            ) {
                HStack(spacing: 8) {
                    Button("Open Dictionary.app") {
                        DictionaryAppLauncher.openDictionaryApp()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Show Guide") {
                        appState.selectedSection = .setup
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        appState.newlyInstalledPackIDs.removeAll()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
        }

        if let notice = appState.recentUpdateNotice {
            BannerCard(
                icon: "checkmark.seal.fill",
                tint: .green,
                title: "Dictionary Updated",
                message: notice
            ) {
                Button {
                    appState.recentUpdateNotice = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }

        if let err = appState.permissionError ?? appState.lastCatalogError {
            BannerCard(
                icon: "exclamationmark.triangle.fill",
                tint: .red,
                title: "Attention Needed",
                message: err
            ) {
                Button("Dismiss") {
                    appState.permissionError = nil
                    appState.lastCatalogError = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private var installedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Installed")
                    .font(.headline)
                Text("(\(appState.installedList.count) · \(appState.formattedTotalInstalledSize))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Explore Installed Words") {
                    appState.selectedSection = .explore
                }
                .buttonStyle(.link)
                .font(.subheadline)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], spacing: 10) {
                ForEach(appState.installedList) { pack in
                    PackRowView(pack: pack)
                }
            }
        }
    }

    @ViewBuilder
    private var recommendationsSection: some View {
        let dynamicRecs = appState.dynamicRecommendations
        if !dynamicRecs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Recommended for Your Languages", systemImage: "sparkles")
                        .font(.headline)
                    Spacer()
                    let topPacks = dynamicRecs.prefix(3).map(\.pack)
                    if topPacks.count >= 2 {
                        Button("Download Top \(topPacks.count)") {
                            appState.downloadPacks(Array(topPacks))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Text("Keep clicking cited word origins offline—these languages appear most often in the etymologies of your selected packs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(spacing: 8) {
                    ForEach(dynamicRecs) { rec in
                        PackRowView(
                            pack: rec.pack,
                            subtitleOverride: rec.primaryReason,
                            badgeText: rec.sourceSummary
                        )
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
            )
        } else if appState.installedList.isEmpty && !appState.starterSuggestions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Suggested Starter Languages", systemImage: "sparkles")
                        .font(.headline)
                    Spacer()
                    Button("Interactive Picker…") {
                        appState.showOnboarding = true
                    }
                    .buttonStyle(.link)
                    .font(.subheadline)
                }
                Text("Select any language to preview an entry and see companion languages suggested automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], spacing: 10) {
                    ForEach(appState.starterSuggestions) { pack in
                        PackRowView(pack: pack)
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
            )
        }
    }

    private var allLanguagesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("All Languages")
                    .font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Filter languages…", text: $searchText)
                        .textFieldStyle(.plain)
                        .frame(width: 180)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.1)))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    CategoryChip(title: "All (\(appState.catalog.packs.count))", isSelected: selectedCategory == nil) {
                        selectedCategory = nil
                    }
                    ForEach(PackCategory.allCases) { category in
                        let count = appState.catalog.packs.filter { $0.category == category }.count
                        if count > 0 {
                            CategoryChip(title: "\(category.displayName) (\(count))", isSelected: selectedCategory == category) {
                                selectedCategory = category
                            }
                        }
                    }
                }
            }

            if filteredCatalog.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], spacing: 10) {
                    ForEach(filteredCatalog) { pack in
                        PackRowView(pack: pack)
                    }
                }
            }
        }
    }
}

private struct CategoryChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

private struct BannerCard<Action: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            action()
        }
        .padding(14)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.25)))
    }
}
