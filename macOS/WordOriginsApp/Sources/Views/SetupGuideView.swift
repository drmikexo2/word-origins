import SwiftUI
import WordOriginsCore

struct SetupGuideView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Using Word Origins in macOS Dictionary")
                        .font(.system(.title, design: .serif, weight: .semibold))
                    Text("Once enabled in Apple's Dictionary app, Word Origins works everywhere on your Mac—Safari, Books, Mail, Notes, PDFs, and Spotlight.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                step1FolderCard
                step2EnableInDictionaryCard
                step3LookUpPlaygroundCard
                autoUpdateInfoCard
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Setup & Guide")
    }

    private var step1FolderCard: some View {
        GuideStepCard(
            number: 1,
            title: "Connect ~/Library/Dictionaries",
            isDone: appState.hasDictionariesAccess
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if appState.hasDictionariesAccess {
                    Text("Connected to \(appState.dictionariesFolderPath). Word Origins can install and automatically update your dictionary packs here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button("Reveal in Finder") {
                            appState.revealDictionariesFolder()
                        }
                        .buttonStyle(.bordered)
                        Button("Change Folder…") {
                            Task { await appState.requestDictionariesFolderAccess() }
                        }
                        .buttonStyle(.bordered)
                    }
                } else {
                    Text("macOS App Sandbox requires your one-time permission before Word Origins can place .dictionary bundles inside your Library/Dictionaries folder.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Choose Dictionaries Folder…") {
                        Task { await appState.requestDictionariesFolderAccess() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var step2EnableInDictionaryCard: some View {
        GuideStepCard(
            number: 2,
            title: "Enable Word Origins in Apple's Dictionary App",
            isDone: false
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Apple keeps Dictionary preferences under your direct control. After downloading language packs, turn them on once:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    InstructionBullet(step: "A", text: "Open Apple's **Dictionary** app using the button below.")
                    InstructionBullet(step: "B", text: "Choose **Dictionary → Settings…** (or press **⌘,**).")
                    InstructionBullet(step: "C", text: "Check the boxes next to your **Word Origins** packs. Drag them higher in the list to show etymologies near the top of Look Up.")
                }

                // Visual mockup of Dictionary → Settings
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle().fill(Color.red.opacity(0.75)).frame(width: 9, height: 9)
                        Circle().fill(Color.yellow.opacity(0.75)).frame(width: 9, height: 9)
                        Circle().fill(Color.green.opacity(0.75)).frame(width: 9, height: 9)
                        Text("Dictionary Settings")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 6)
                    }
                    Divider()
                    let previewPacks = appState.installedList.isEmpty
                        ? Array(appState.starterSuggestions.prefix(2))
                        : Array(appState.installedList.prefix(4))
                    ForEach(previewPacks) { pack in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.square.fill")
                                .foregroundStyle(Color.accentColor)
                            Text("Word Origins — \(pack.name)")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text(pack.includedLanguages.prefix(2).joined(separator: ", "))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.square.fill")
                            .foregroundStyle(.secondary)
                        Text("New Oxford American Dictionary")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))

                HStack(spacing: 10) {
                    Button {
                        DictionaryAppLauncher.openDictionaryApp()
                        appState.newlyInstalledPackIDs.removeAll()
                    } label: {
                        Label("Open Dictionary.app", systemImage: "book.closed.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        let sample = appState.playgroundSampleWords.first?.word ?? "etymology"
                        DictionaryAppLauncher.openWordInDictionary(sample)
                    } label: {
                        Label("Open Sample Word in Dictionary", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private var step3LookUpPlaygroundCard: some View {
        GuideStepCard(
            number: 3,
            title: "Try System-Wide Look Up Right Here",
            isDone: false
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Use any macOS Look Up gesture on the words below—once Word Origins is checked in Dictionary Settings, its etymology appears right inside the popup:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    GestureBadge(icon: "hand.tap", title: "Force Click", subtitle: "Press firmly on trackpad")
                    GestureBadge(icon: "hand.point.up.left", title: "Three-Finger Tap", subtitle: "Tap word with 3 fingers")
                    GestureBadge(icon: "command", title: "⌃⌘D", subtitle: "Hover word & press keys")
                    GestureBadge(icon: "cursorarrow.click.2", title: "Right-Click", subtitle: "Choose Look Up")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Live Look Up Playground")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    LookUpPlaygroundView(words: appState.playgroundSampleWords)
                        .frame(height: 68)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12)))
                }
            }
        }
    }

    private var autoUpdateInfoCard: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 4) {
                Text("Automatic Monthly Wiktionary Updates")
                    .font(.subheadline.weight(.semibold))
                Text("Word Origins checks for updated monthly editions automatically and swaps changed packs atomically in-place so your Dictionary Settings checkboxes stay preserved. App updates arrive automatically through the Mac App Store.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct GuideStepCard<Content: View>: View {
    let number: Int
    let title: String
    let isDone: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(isDone ? Color.green : Color.accentColor)
                    .frame(width: 28, height: 28)
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                } else {
                    Text("\(number)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }
}

private struct InstructionBullet: View {
    let step: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(step)
                .font(.caption2.weight(.bold))
                .frame(width: 18, height: 18)
                .background(Color.accentColor.opacity(0.14), in: Circle())
                .foregroundStyle(Color.accentColor)
            Text(text)
                .font(.subheadline)
        }
    }
}

private struct GestureBadge: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(Color.accentColor)
            Text(title)
                .font(.caption.weight(.semibold))
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
    }
}
