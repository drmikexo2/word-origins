import SwiftUI
import WordOriginsCore

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }

            storageTab
                .tabItem { Label("Storage", systemImage: "internaldrive") }

            aboutTab
                .tabItem { Label("About & Credits", systemImage: "info.circle") }
        }
        .padding(16)
    }

    private var generalTab: some View {
        @Bindable var state = appState

        return Form {
            Section("Monthly Dictionary Updates") {
                Toggle("Check for updated Wiktionary editions automatically", isOn: $state.autoCheckUpdates)
                Toggle("Download & install updates in the background", isOn: $state.autoDownloadUpdates)
                    .disabled(!appState.autoCheckUpdates)

                HStack {
                    if let last = appState.lastCheckDate {
                        Text("Last checked: \(last.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Not checked yet this session")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Check Now") {
                        Task { await appState.refreshCatalog(force: true) }
                    }
                    .disabled(appState.isRefreshingCatalog)
                }
            }

            Section("Dictionaries Folder") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.hasDictionariesAccess ? "Connected" : "Not Connected")
                            .font(.subheadline.weight(.medium))
                        Text(appState.dictionariesFolderPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button("Choose…") {
                        Task { await appState.requestDictionariesFolderAccess() }
                    }
                }
            }

            Section("Catalog Feed") {
                TextField("Catalog JSON URL", text: $state.catalogURLString)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Reset to Default") {
                        appState.catalogURLString = AppState.defaultCatalogURL
                    }
                    Spacer()
                    Button("Reload Catalog") {
                        Task { await appState.refreshCatalog(force: true) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var storageTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Installed Packs")
                        .font(.headline)
                    Text("\(appState.installedList.count) installed · \(appState.formattedTotalInstalledSize) on disk")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear Download Cache") {
                    appState.clearDownloadCache()
                }
            }

            if appState.installedList.isEmpty {
                ContentUnavailableView(
                    "No Packs Installed",
                    systemImage: "internaldrive",
                    description: Text("Downloaded language packs will appear here.")
                )
            } else {
                List(appState.installedList) { pack in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pack.name).font(.subheadline.weight(.medium))
                            Text("Edition \(appState.installedPacks[pack.id]?.receipt.edition ?? pack.edition)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let info = appState.installedPacks[pack.id] {
                            Text(ByteCountFormatter.string(fromByteCount: info.diskBytes, countStyle: .file))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Button(role: .destructive) {
                            appState.removePack(pack.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "book.closed.circle.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Word Origins")
                        .font(.system(.title2, design: .serif, weight: .semibold))
                    Text("Offline Etymology Dictionaries for macOS")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            Text("Sources & License")
                .font(.headline)
            Text("Entry text is adapted from English Wiktionary contributors through Kaikki.org and Wiktextract. Adapted dictionary content is licensed under Creative Commons Attribution-ShareAlike 4.0 International (CC BY-SA 4.0).")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                if let url = URL(string: "https://en.wiktionary.org/") {
                    Link("Wiktionary", destination: url)
                }
                if let url = URL(string: "https://kaikki.org/dictionary/") {
                    Link("Kaikki.org", destination: url)
                }
                if let url = URL(string: appState.catalog.licenseUrl) {
                    Link("CC BY-SA 4.0 License", destination: url)
                }
            }
            .font(.caption)

            Spacer()
        }
        .padding(8)
    }
}
