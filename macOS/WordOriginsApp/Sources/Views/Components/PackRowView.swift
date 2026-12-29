import SwiftUI
import WordOriginsCore

struct PackRowView: View {
    @Environment(AppState.self) private var appState
    let pack: LanguagePack
    var subtitleOverride: String? = nil
    var badgeText: String? = nil

    private var installedInfo: InstalledPackInfo? { appState.installedPacks[pack.id] }
    private var activity: PackActivity { appState.packActivities[pack.id] ?? .idle }
    private var hasUpdate: Bool { installedInfo?.receipt.hasUpdate(comparedTo: pack) ?? false }
    private var isSelected: Bool { appState.inspectedPackId == pack.id && appState.isInspectorPresented }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(pack.name)
                        .font(.headline)
                    if pack.nativeName != pack.name {
                        Text(pack.nativeName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text("· \(pack.formattedWordCount)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let badgeText, !badgeText.isEmpty {
                        Text(badgeText)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(subtitleOverride ?? pack.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                if case .failed(let message) = activity {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            actionControl
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.10) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            appState.inspectPack(pack.id)
        }
    }

    @ViewBuilder
    private var actionControl: some View {
        switch activity {
        case .queued:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Queued").font(.caption).foregroundStyle(.secondary)
                Button {
                    appState.cancelDownload(packId: pack.id)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        case .downloading(let fraction, _, _):
            HStack(spacing: 8) {
                VStack(alignment: .trailing, spacing: 2) {
                    ProgressView(value: fraction)
                        .frame(width: 84)
                    Text("\(Int(fraction * 100))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Button {
                    appState.cancelDownload(packId: pack.id)
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Cancel download")
            }
        case .verifying:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Verifying…").font(.caption).foregroundStyle(.secondary)
            }
        case .installing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Installing…").font(.caption).foregroundStyle(.secondary)
            }
        case .idle, .failed:
            if hasUpdate {
                Button {
                    appState.downloadPack(pack)
                } label: {
                    Label("Update", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else if installedInfo != nil {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(pack.formattedInstalledSize)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    appState.downloadPack(pack)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down.circle")
                        Text(pack.formattedDownloadSize)
                            .monospacedDigit()
                    }
                    .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }
}
