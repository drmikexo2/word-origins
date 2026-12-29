import SwiftUI
import WordOriginsCore

struct OnboardingSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var step: Int = 0
    @State private var selectedPackIDs: Set<String> = []

    private var selectedPacks: [LanguagePack] {
        appState.catalog.packs.filter { selectedPackIDs.contains($0.id) }
    }

    private var selectedExtraCompanions: [LanguagePack] {
        let starterIDs = Set(appState.starterSuggestions.map(\.id))
        return selectedPacks.filter { !starterIDs.contains($0.id) }
    }

    private var liveCompanions: [AggregatedRecommendation] {
        RecommendationEngine.recommendedPacks(for: selectedPackIDs, catalog: appState.catalog, limit: 6)
    }

    private var totalSelectedDownloadSize: String {
        let bytes = selectedPacks.reduce(Int64(0)) { $0 + $1.downloadBytes }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to Word Origins")
                        .font(.system(.title2, design: .serif, weight: .semibold))
                    Text("Step \(step + 1) of 3 — \(stepSubtitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { idx in
                        Capsule()
                            .fill(idx <= step ? Color.accentColor : Color.secondary.opacity(0.25))
                            .frame(width: idx == step ? 22 : 8, height: 6)
                    }
                }
            }
            .padding(20)

            Divider()

            Group {
                switch step {
                case 0: pickLanguagesStep
                case 1: connectFolderStep
                default: finishStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Footer Navigation
            HStack {
                if step > 0 {
                    Button("Back") { withAnimation { step -= 1 } }
                } else {
                    Button("Skip for Now") {
                        appState.hasCompletedOnboarding = true
                        dismiss()
                    }
                    .foregroundStyle(.secondary)
                }
                Spacer()
                footerPrimaryButton
            }
            .padding(16)
        }
        .onAppear {
            if selectedPackIDs.isEmpty, let first = appState.starterSuggestions.first {
                selectedPackIDs.insert(first.id)
            }
        }
    }

    private var stepSubtitle: String {
        switch step {
        case 0: return "Choose your starter languages"
        case 1: return "Connect ~/Library/Dictionaries"
        default: return "Enable in Apple's Dictionary app"
        }
    }

    private var pickLanguagesStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Pick the languages you want offline. As you select a language—like Japanese or Spanish—Word Origins suggests its most cited companion languages below.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 10)], spacing: 10) {
                    ForEach(appState.starterSuggestions) { pack in
                        let picked = selectedPackIDs.contains(pack.id)
                        Button {
                            withAnimation(.snappy) {
                                if picked {
                                    selectedPackIDs.remove(pack.id)
                                } else {
                                    selectedPackIDs.insert(pack.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked ? Color.accentColor : Color.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(pack.name).font(.subheadline.weight(.medium))
                                    Text("\(pack.formattedWordCount) · \(pack.formattedDownloadSize)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(
                                picked ? Color.accentColor.opacity(0.11) : Color(nsColor: .controlBackgroundColor),
                                in: RoundedRectangle(cornerRadius: 9)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .strokeBorder(picked ? Color.accentColor : Color.primary.opacity(0.1))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !selectedExtraCompanions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Added Companions")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 8)], spacing: 8) {
                            ForEach(selectedExtraCompanions) { pack in
                                Button {
                                    withAnimation(.snappy) {
                                        _ = selectedPackIDs.remove(pack.id)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(pack.name).font(.caption.weight(.semibold))
                                            Text("\(pack.formattedWordCount) · \(pack.formattedDownloadSize)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "xmark")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(8)
                                    .background(Color.accentColor.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.6)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                if !liveCompanions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Suggested Companions for Your Selection", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                        Text("Click any companion to include it so cited roots open offline instead of leaving Dictionary:")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 8)], spacing: 8) {
                            ForEach(liveCompanions) { rec in
                                Button {
                                    withAnimation(.snappy) {
                                        _ = selectedPackIDs.insert(rec.pack.id)
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                        VStack(alignment: .leading, spacing: 1) {
                                            HStack(spacing: 5) {
                                                Text(rec.pack.name).font(.caption.weight(.semibold))
                                                Text("· \(rec.pack.formattedWordCount) · \(rec.pack.formattedDownloadSize)")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            Text(rec.primaryReason)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(9)
                                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.25)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color.accentColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(20)
        }
    }

    private var connectFolderStep: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: appState.hasDictionariesAccess ? "checkmark.circle.fill" : "folder.badge.plus")
                .font(.system(size: 46))
                .foregroundStyle(appState.hasDictionariesAccess ? Color.green : Color.accentColor)

            Text(appState.hasDictionariesAccess ? "Dictionaries Folder Connected" : "Allow Access to ~/Library/Dictionaries")
                .font(.title3.weight(.semibold))

            Text("Apple's Dictionary app reads custom dictionaries from your Library/Dictionaries folder. Click below once to grant permission—the folder picker opens right to it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            if let err = appState.permissionError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }

            Button {
                Task {
                    let granted = await appState.requestDictionariesFolderAccess()
                    if granted {
                        startSelectedDownloadsAndAdvance()
                    }
                }
            } label: {
                Label(
                    appState.hasDictionariesAccess ? "Change Dictionaries Folder…" : "Choose Dictionaries Folder…",
                    systemImage: "folder"
                )
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Spacer()
        }
        .padding(24)
    }

    private var finishStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "book.closed.fill")
                    .font(.largeTitle)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You're All Set!")
                        .font(.title3.weight(.semibold))
                    Text("Your selected languages are downloading in the background. Open Apple's Dictionary app, press ⌘, (Settings), and check Word Origins.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Try Look Up Once Enabled")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                LookUpPlaygroundView(words: appState.playgroundSampleWords)
                    .frame(height: 68)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))
            }

            HStack(spacing: 10) {
                Button {
                    DictionaryAppLauncher.openDictionaryApp()
                } label: {
                    Label("Open Dictionary.app", systemImage: "book.closed")
                }
                .buttonStyle(.borderedProminent)

                Button("Open Setup & Guide") {
                    appState.hasCompletedOnboarding = true
                    appState.selectedSection = .setup
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
            Spacer()
        }
        .padding(24)
    }

    @ViewBuilder
    private var footerPrimaryButton: some View {
        switch step {
        case 0:
            Button(selectedPacks.isEmpty ? "Continue Without Downloading" : "Continue (\(selectedPacks.count) · \(totalSelectedDownloadSize))") {
                withAnimation {
                    if appState.hasDictionariesAccess {
                        startSelectedDownloadsAndAdvance()
                    } else {
                        step = 1
                    }
                }
            }
            .buttonStyle(.borderedProminent)
        case 1:
            Button(appState.hasDictionariesAccess ? "Download & Finish" : "Skip Folder Setup") {
                if appState.hasDictionariesAccess {
                    startSelectedDownloadsAndAdvance()
                } else {
                    withAnimation { step = 2 }
                }
            }
            .buttonStyle(.borderedProminent)
        default:
            Button("Done") {
                appState.hasCompletedOnboarding = true
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func startSelectedDownloadsAndAdvance() {
        let toDownload = selectedPacks.filter { appState.installedPacks[$0.id] == nil }
        if !toDownload.isEmpty {
            appState.downloadPacks(toDownload)
        }
        withAnimation { step = 2 }
    }
}
