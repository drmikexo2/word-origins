import SwiftUI
import WordOriginsCore

struct LanguageInspectorView: View {
    @Environment(AppState.self) private var appState
    let pack: LanguagePack

    private var installedInfo: InstalledPackInfo? { appState.installedPacks[pack.id] }
    private var activity: PackActivity { appState.packActivities[pack.id] ?? .idle }
    private var hasUpdate: Bool { installedInfo?.receipt.hasUpdate(comparedTo: pack) ?? false }

    private var companions: [CompanionRecommendation] {
        RecommendationEngine.companions(
            for: pack.id,
            excluding: [],
            catalog: appState.catalog,
            limit: 6
        )
    }

    private var uninstalledCompanions: [CompanionRecommendation] {
        companions.filter { !appState.activePackIDs.contains($0.pack.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                primaryActions
                metadataSection

                if let sample = pack.sampleEntry {
                    samplePreviewSection(sample)
                }

                if !companions.isEmpty {
                    companionsSection
                }
            }
            .padding(16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(pack.name)
                    .font(.system(.title2, design: .serif, weight: .semibold))
                Spacer()
                Text(pack.category.displayName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
            }
            if pack.nativeName != pack.name {
                Text(pack.nativeName)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            Text(pack.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var primaryActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch activity {
            case .queued, .verifying, .installing:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(activity == .verifying ? "Verifying SHA-256…" : activity == .installing ? "Installing into Dictionaries…" : "Queued…")
                        .font(.subheadline)
                    Spacer()
                    Button("Cancel") { appState.cancelDownload(packId: pack.id) }
                        .controlSize(.small)
                }
            case .downloading(let fraction, let received, let total):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: fraction)
                    HStack {
                        Text("\(ByteCountFormatter.string(fromByteCount: received, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { appState.cancelDownload(packId: pack.id) }
                            .controlSize(.small)
                    }
                }
            case .idle, .failed:
                if hasUpdate {
                    Button {
                        appState.downloadPack(pack)
                    } label: {
                        Label("Update to Edition \(pack.edition) (\(pack.formattedDownloadSize))", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else if installedInfo != nil {
                    HStack(spacing: 8) {
                        Button {
                            if let firstWord = pack.sampleWords.first {
                                appState.searchAndOpenWord(firstWord)
                            } else {
                                appState.selectedSection = .explore
                            }
                        } label: {
                            Label("Explore Words", systemImage: "book.pages")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)

                        Button(role: .destructive) {
                            appState.removePack(pack.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .help("Remove \(pack.name) pack from Dictionaries")
                    }
                } else {
                    Button {
                        appState.downloadPack(pack)
                    } label: {
                        Label("Download \(pack.name) (\(pack.formattedDownloadSize))", systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    if let topCompanions = Array(uninstalledCompanions.prefix(2)) as [CompanionRecommendation]?, !topCompanions.isEmpty {
                        let bundlePacks = [pack] + topCompanions.map(\.pack)
                        let names = topCompanions.map(\.pack.name).joined(separator: " + ")
                        Button {
                            appState.downloadPacks(bundlePacks)
                        } label: {
                            Label("Download with \(names)", systemImage: "sparkles")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                if case .failed(let message) = activity {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Includes").foregroundStyle(.secondary)
                    Text(pack.includedLanguages.joined(separator: ", "))
                }
                GridRow {
                    Text("Words").foregroundStyle(.secondary)
                    Text("\(pack.headwordCount.formatted()) words")
                }
                GridRow {
                    Text("Download").foregroundStyle(.secondary)
                    Text("\(pack.formattedDownloadSize) (expands to \(pack.formattedInstalledSize))")
                }
                GridRow {
                    Text("Edition").foregroundStyle(.secondary)
                    Text(installedInfo?.receipt.edition ?? pack.edition)
                }
            }
            .font(.caption)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func samplePreviewSection(_ sample: SampleEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Sample Entry")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                if installedInfo != nil {
                    Button("Open in Dictionary") {
                        DictionaryAppLauncher.openWordInDictionary(sample.word)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            DictionaryWebView(
                bodyHTML: sample.html,
                css: appState.bundledCSS,
                compact: true,
                onReferenceClick: { entryId, bundleId, term in
                    if let targetPack = appState.catalog.pack(bundleId: bundleId) {
                        appState.inspectPack(targetPack.id)
                    } else {
                        appState.handleDictionaryLink(entryId: entryId, bundleId: bundleId, displayTerm: term)
                    }
                }
            )
            .frame(height: 170)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
        }
    }

    private var companionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Pairs Well With \(pack.name)", systemImage: "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)

            Text("Languages most frequently cited inside \(pack.name) word origins:")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(companions) { rec in
                    let isInstalled = appState.installedPacks[rec.pack.id] != nil
                    let isBusy = appState.packActivities[rec.pack.id]?.isBusy == true
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(rec.pack.name)
                                    .font(.subheadline.weight(.medium))
                                Text("· \(rec.pack.formattedWordCount)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(rec.citationSummary.map { "\(rec.reason) · \($0)" } ?? rec.reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        if isInstalled {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else if isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Button {
                                appState.downloadPack(rec.pack)
                            } label: {
                                Label("Add", systemImage: "plus")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        appState.inspectPack(rec.pack.id)
                    }
                }
            }
        }
    }
}
