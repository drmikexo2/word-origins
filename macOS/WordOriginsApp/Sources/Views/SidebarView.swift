import SwiftUI
import WordOriginsCore

struct SidebarView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState

        VStack(spacing: 0) {
            List(selection: Binding<SidebarSection?>(
                get: { state.selectedSection },
                set: { if let v = $0 { state.selectedSection = v } }
            )) {
                Section("Word Origins") {
                    ForEach(SidebarSection.allCases) { section in
                        Label {
                            HStack {
                                Text(section.title)
                                Spacer()
                                badge(for: section)
                            }
                        } icon: {
                            Image(systemName: section.systemImage)
                        }
                        .tag(section)
                    }
                }

                if !appState.installedList.isEmpty {
                    Section("Installed Packs") {
                        ForEach(appState.installedList) { pack in
                            Button {
                                appState.selectedSection = .languages
                                appState.inspectPack(pack.id)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(pack.name)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if appState.packActivities[pack.id]?.isBusy == true {
                                        ProgressView().controlSize(.mini)
                                    } else if appState.installedPacks[pack.id]?.receipt.hasUpdate(comparedTo: pack) == true {
                                        Circle()
                                            .fill(Color.accentColor)
                                            .frame(width: 7, height: 7)
                                            .help("Update available")
                                    } else {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(appState.hasDictionariesAccess ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(appState.hasDictionariesAccess ? "Dictionaries Connected" : "Folder Setup Needed")
                        .font(.caption.weight(.medium))
                }
                Text(footerSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 225, max: 260)
    }

    private var footerSummary: String {
        let count = appState.installedPacks.count
        if count == 0 {
            return "Catalog edition \(appState.catalog.edition)"
        }
        let noun = count == 1 ? "pack" : "packs"
        return "\(count) \(noun) · \(appState.formattedTotalInstalledSize)"
    }

    @ViewBuilder
    private func badge(for section: SidebarSection) -> some View {
        switch section {
        case .languages:
            let updates = appState.updatesAvailable.count
            if updates > 0 {
                Text("\(updates)")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
            } else if !appState.installedPacks.isEmpty {
                Text("\(appState.installedPacks.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .explore:
            EmptyView()
        case .setup:
            if !appState.hasDictionariesAccess || !appState.newlyInstalledPackIDs.isEmpty {
                Image(systemName: "circle.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(.orange)
            }
        }
    }
}
